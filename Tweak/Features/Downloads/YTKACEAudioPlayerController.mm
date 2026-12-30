#import "YTKACEAudioPlayerController.h"
#import "../../YTKACE.h"
#import "YTKACEDownloadPlayerController.h"
#import "MediaArtwork.h"
#import "MusicMetadata.h"
#import "Lyrics.h"
#import "GlobalDownloadMiniPlayer.h"
#import "DownloadSponsor.h"
#import "../../Settings/YTKACESettingsPages.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../../UI/OverlayButtonHost.h"

#import <AVFoundation/AVFoundation.h>

static void YTKACEStyleAudioSlider(UISlider *slider) {
    UIImage *fill = [YTKACEProgressFillImage(240.0, 4.0) resizableImageWithCapInsets:UIEdgeInsetsZero
                                                                         resizingMode:UIImageResizingModeStretch];
    [slider setMinimumTrackImage:fill forState:UIControlStateNormal];
    UIColor *tint = YTKACEProgressScrubberTint();
    for (NSNumber *size in @[@14.0, @22.0]) {
        CGFloat diameter = size.doubleValue;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
            initWithSize:CGSizeMake(diameter, diameter)];
        UIImage *thumb = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            [tint setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0.0, 0.0, diameter, diameter)] fill];
        }];
        [slider setThumbImage:thumb forState:diameter < 20.0 ? UIControlStateNormal : UIControlStateHighlighted];
    }
}

static NSString *YTKACEAudioTime(NSTimeInterval value) {
    if (!isfinite(value) || value < 0.0) return @"0:00";
    NSInteger seconds = (NSInteger)floor(value);
    return [NSString stringWithFormat:@"%ld:%02ld",
        (long)(seconds / 60), (long)(seconds % 60)];
}

// Seek badge drawn by hand instead of using the SF arrow.clockwise
// symbol: that glyph's ring is not centred in its frame (arrowhead at
// the top), so the seconds number inside it kept looking off-centre
// no matter the offset. Here the ring, arrowhead and number all share
// one exact centre, for one- and two-digit numbers alike.
static UIImage *YTKACESeekBadgeImage(CGFloat direction, NSInteger seconds) {
    CGFloat size = 42.0;
    CGFloat centre = size * 0.5;
    CGFloat radius = 15.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
        initWithSize:CGSizeMake(size, size)];
    return [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
        CGFloat startAngle = (direction > 0.0 ? 20.0 : 160.0) * M_PI / 180.0;
        CGFloat endAngle = (direction > 0.0 ? 300.0 : 240.0) * M_PI / 180.0;
        UIBezierPath *arc = [UIBezierPath
            bezierPathWithArcCenter:CGPointMake(centre, centre)
                             radius:radius
                         startAngle:startAngle
                           endAngle:endAngle
                          clockwise:direction > 0.0];
        arc.lineWidth = 4.5;
        arc.lineCapStyle = kCGLineCapRound;
        [UIColor.whiteColor setStroke];
        [arc stroke];
        // Arrowhead at the arc's end, pointing along the direction of
        // travel (right for forward, left for back).
        CGPoint end = CGPointMake(centre + radius * cos(endAngle),
                                  centre + radius * sin(endAngle));
        CGPoint tangent = direction > 0.0
            ? CGPointMake(-sin(endAngle), cos(endAngle))
            : CGPointMake(sin(endAngle), -cos(endAngle));
        CGPoint perpendicular = CGPointMake(-tangent.y, tangent.x);
        CGPoint tip = CGPointMake(end.x + tangent.x * 8.0,
                                  end.y + tangent.y * 8.0);
        CGPoint base = CGPointMake(end.x - tangent.x * 3.0,
                                   end.y - tangent.y * 3.0);
        UIBezierPath *head = [UIBezierPath bezierPath];
        [head moveToPoint:tip];
        [head addLineToPoint:CGPointMake(base.x + perpendicular.x * 6.5,
                                         base.y + perpendicular.y * 6.5)];
        [head addLineToPoint:CGPointMake(base.x - perpendicular.x * 6.5,
                                         base.y - perpendicular.y * 6.5)];
        [head closePath];
        [UIColor.whiteColor setFill];
        [head fill];
        // Number centred on the same centre by its digit ink (cap
        // height), not the font's line box, which sits digits high.
        UIFont *font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
        NSString *text = [NSString stringWithFormat:@"%ld", (long)seconds];
        NSDictionary *attributes = @{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: UIColor.whiteColor,
        };
        CGSize textSize = [text sizeWithAttributes:attributes];
        CGFloat rectY = centre + font.capHeight * 0.5 - font.ascender;
        [text drawInRect:CGRectMake(centre - textSize.width * 0.5, rectY,
                                    textSize.width, textSize.height)
          withAttributes:attributes];
    }];
}

static NSCache *YTKACEQueueInfoCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 400;
    });
    return cache;
}

static void YTKACELoadQueueInfo(NSURL *URL, void (^completion)(NSDictionary *info)) {
    static NSMutableDictionary<NSString *, NSMutableArray *> *pending;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ pending = [NSMutableDictionary dictionary]; });
    NSString *key = URL.path;
    NSMutableArray *waiting = pending[key];
    if (waiting != nil) {
        [waiting addObject:[completion copy]];
        return;
    }
    pending[key] = [NSMutableArray arrayWithObject:[completion copy]];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary *info = [NSMutableDictionary dictionary];
        UIImage *artwork = YTKACEMediaArtworkImage(URL);
        if (artwork != nil && artwork.size.width > 0.0 && artwork.size.height > 0.0) {
            CGFloat side = 44.0;
            UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
                initWithSize:CGSizeMake(side, side)];
            info[@"thumb"] = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
                CGSize size = artwork.size;
                CGFloat scale = MAX(side / size.width, side / size.height);
                CGSize drawn = CGSizeMake(size.width * scale, size.height * scale);
                [artwork drawInRect:CGRectMake((side - drawn.width) * 0.5, (side - drawn.height) * 0.5,
                                               drawn.width, drawn.height)];
            }];
        }
        NSTimeInterval duration = CMTimeGetSeconds([AVURLAsset URLAssetWithURL:URL options:nil].duration);
        info[@"duration"] = @(isfinite(duration) && duration > 0.0 ? duration : 0.0);
        NSString *artist = YTKACEMusicArtistForURL(URL);
        if (artist.length != 0) info[@"channel"] = artist;
        dispatch_async(dispatch_get_main_queue(), ^{
            [YTKACEQueueInfoCache() setObject:info forKey:key];
            NSArray *callbacks = pending[key];
            [pending removeObjectForKey:key];
            for (void (^callback)(NSDictionary *) in callbacks) callback(info);
        });
    });
}

@interface YTKACEQueueCell : UITableViewCell
@property(nonatomic, strong) UIImageView *thumb;
@property(nonatomic, strong) UILabel *title;
@property(nonatomic, strong) UILabel *detail;
@property(nonatomic, strong) UIImageView *playing;
@property(nonatomic, copy) NSURL *URL;
@end

@implementation YTKACEQueueCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self != nil) {
        self.backgroundColor = UIColor.clearColor;
        self.thumb = [UIImageView new];
        self.thumb.contentMode = UIViewContentModeScaleAspectFill;
        self.thumb.clipsToBounds = YES;
        self.thumb.layer.cornerRadius = 6.0;
        self.thumb.tintColor = UIColor.systemGrayColor;
        self.title = [UILabel new];
        self.title.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        self.detail = [UILabel new];
        self.detail.font = [UIFont systemFontOfSize:12.0];
        self.detail.textColor = UIColor.secondaryLabelColor;
        self.playing = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"speaker.wave.2.fill"]];
        self.playing.contentMode = UIViewContentModeScaleAspectFit;
        UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[self.title, self.detail]];
        labels.axis = UILayoutConstraintAxisVertical;
        labels.spacing = 2.0;
        for (UIView *view in @[self.thumb, labels, self.playing]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [self.contentView addSubview:view];
        }
        [NSLayoutConstraint activateConstraints:@[
            [self.thumb.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [self.thumb.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [self.thumb.widthAnchor constraintEqualToConstant:44.0],
            [self.thumb.heightAnchor constraintEqualToConstant:44.0],
            [labels.leadingAnchor constraintEqualToAnchor:self.thumb.trailingAnchor constant:12.0],
            [labels.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [self.playing.leadingAnchor constraintEqualToAnchor:labels.trailingAnchor constant:8.0],
            [self.playing.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-6.0],
            [self.playing.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [self.playing.widthAnchor constraintEqualToConstant:18.0]
        ]];
    }
    return self;
}

@end

@interface YTKACEAudioPlayerController ()
    <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate>
@property(nonatomic, strong) YTKACEDownloadPlaybackSession *session;
@property(nonatomic, strong) UIImageView *artworkView;
@property(nonatomic, strong) UIView *seekOverlayView;
@property(nonatomic, strong) UIView *seekRippleView;
@property(nonatomic, strong) UIView *seekShadeView;
@property(nonatomic, strong) UIImageView *seekIconView;
@property(nonatomic, assign) NSInteger seekAccumulatedSeconds;
@property(nonatomic, assign) CGFloat seekDirection;
@property(nonatomic, assign) NSUInteger seekFeedbackGeneration;
@property(nonatomic, strong) UILabel *positionLabel;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *channelLabel;
@property(nonatomic, strong) UILabel *elapsedLabel;
@property(nonatomic, strong) UILabel *durationLabel;
@property(nonatomic, strong) UISlider *slider;
@property(nonatomic, strong) UIButton *playButton;
@property(nonatomic, strong) UIButton *repeatButton;
@property(nonatomic, strong) UIView *topBar;
@property(nonatomic, strong) UIView *controlsView;
@property(nonatomic, strong) UIView *queuePanel;
@property(nonatomic, strong) UIView *queueHeader;
@property(nonatomic, strong) UIView *grabber;
@property(nonatomic, strong) UILabel *queueTitle;
@property(nonatomic, strong) UILabel *queueSubtitle;
@property(nonatomic, strong) UIView *miniRow;
@property(nonatomic, strong) NSLayoutConstraint *miniHeight;
@property(nonatomic, strong) UIImageView *miniArtwork;
@property(nonatomic, strong) UILabel *miniTitle;
@property(nonatomic, strong) UILabel *miniChannel;
@property(nonatomic, strong) UIButton *miniPlay;
@property(nonatomic, strong) UITableView *queueTable;
@property(nonatomic, strong) NSLayoutConstraint *queueHeight;
@property(nonatomic, assign) NSInteger queueState;
@property(nonatomic, assign) BOOL draggingQueue;
@property(nonatomic, assign) BOOL tableDrivesQueue;
@property(nonatomic, assign) BOOL tablePanIgnored;
@property(nonatomic, assign) CGFloat dragStartHeight;
@property(nonatomic, assign) CGFloat dragBaseline;
@property(nonatomic, strong) UIView *optionsView;
@property(nonatomic, strong) UIView *optionsCard;
@property(nonatomic, strong) UILabel *speedDetail;
@property(nonatomic, strong) UILabel *sleepDetail;
@property(nonatomic, strong) UILabel *autoplayDetail;
@property(nonatomic, strong) id timeObserver;
@property(nonatomic, assign) BOOL scrubbing;
@property(nonatomic, assign) BOOL hasAppeared;
@property(nonatomic, copy) NSURL *artworkURL;
@property(nonatomic, strong) UIButton *lyricsButton;
@property(nonatomic, strong) UIButton *romanButton;
@property(nonatomic, assign) BOOL romanEnabled;
@property(nonatomic, strong) UIColor *coverTint;
@property(nonatomic, strong) UIView *lyricsPanel;
@property(nonatomic, strong) UITableView *lyricsTable;
@property(nonatomic, strong) UILabel *lyricsStatus;
@property(nonatomic, strong) NSArray<NSDictionary *> *lyricLines;
@property(nonatomic, assign) NSInteger currentLyricIndex;
@property(nonatomic, assign) BOOL lyricsVisible;
@property(nonatomic, copy) NSURL *lyricsURL;
@property(nonatomic, assign) BOOL dismissingPlayer;
@property(nonatomic, assign) CGFloat dismissOffset;
@property(nonatomic, assign) BOOL dismissDragLocked;
@property(nonatomic, assign) BOOL dismissDragRejected;
@property(nonatomic, strong) UIView *backgroundView;
@property(nonatomic, strong) UIView *morphCard;
@property(nonatomic, strong) UIView *morphProgress;
@property(nonatomic, strong) UIButton *previousButton;
@property(nonatomic, strong) UIButton *nextButton;
@property(nonatomic, strong) UIButton *shuffleButton;
@property(nonatomic, assign) CGFloat morphProgressValue;
@property(nonatomic, assign) BOOL didExpand;
@property(nonatomic, strong) UILabel *morphTitle;
@property(nonatomic, strong) UILabel *morphChannel;
@property(nonatomic, assign) CGRect morphCachedTarget;
@property(nonatomic, assign) CGRect morphCachedColumn;
@property(nonatomic, assign) CGPoint morphCachedCoverFrom;
@property(nonatomic, assign) CGPoint morphCachedTitleFrom;
@property(nonatomic, assign) CGPoint morphCachedChannelFrom;
@property(nonatomic, strong) NSArray<NSValue *> *morphCachedControlFrom;
@property(nonatomic, assign) BOOL morphGeometryCached;
@end

@implementation YTKACEAudioPlayerController

- (void)applyTheme {
    self.view.backgroundColor = UIColor.clearColor;
    self.backgroundView.backgroundColor = self.coverTint ?:
        YTKACEInterfaceBackgroundColor(self.traitCollection);
    self.morphCard.backgroundColor =
        [UIColor colorWithWhite:0.13 alpha:0.97];
    self.queuePanel.backgroundColor =
        YTKACEInterfaceSurfaceColor(self.traitCollection);
    self.miniArtwork.backgroundColor =
        YTKACEInterfaceBackgroundColor(self.traitCollection);
    self.optionsCard.backgroundColor =
        YTKACEInterfaceSurfaceColor(self.traitCollection);
    self.artworkView.backgroundColor =
        YTKACEInterfaceSurfaceColor(self.traitCollection);
    BOOL tinted = self.coverTint != nil;
    self.titleLabel.textColor = tinted ? UIColor.whiteColor : UIColor.labelColor;
    UIColor *secondary = tinted ? [UIColor colorWithWhite:1.0 alpha:0.72]
                                : UIColor.secondaryLabelColor;
    self.channelLabel.textColor = secondary;
    self.positionLabel.textColor = secondary;
    self.elapsedLabel.textColor = secondary;
    self.durationLabel.textColor = secondary;
    YTKACEStyleAudioSlider(self.slider);
    self.slider.maximumTrackTintColor = UIColor.tertiaryLabelColor;
    self.playButton.tintColor = UIColor.labelColor;
    self.lyricsPanel.backgroundColor = self.coverTint != nil
        ? [self.coverTint colorWithAlphaComponent:0.55]
        : YTKACEInterfaceSurfaceColor(self.traitCollection);
    self.lyricsButton.tintColor = self.lyricsVisible
        ? UIColor.systemRedColor : UIColor.labelColor;
    [self.lyricsTable reloadData];
    [self.queueTable reloadData];
}

- (instancetype)initWithSession:(YTKACEDownloadPlaybackSession *)session {
    self = [super initWithNibName:nil bundle:nil];
    if (self != nil) {
        self.session = session;
        // OverFullScreen keeps the presenting UI (downloads list / mini bar)
// in the hierarchy, so swipe-down reveals the real UI behind the
        // player instead of a black void.
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self buildPlayer];
    [self buildLyrics];
    [self buildQueue];
    [self buildOptions];
    // Swipe down anywhere on the player (cover, header, lyrics at top)
    // minimises, like the chevron. Full-screen presentation has no
    // built-in sheet swipe, so this is explicit.
    UIPanGestureRecognizer *dismissPan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(playerPanned:)];
    dismissPan.delegate = self;
    dismissPan.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:dismissPan];
    [self applyTheme];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(playbackChanged:)
        name:YTKACEDownloadPlaybackDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(playbackChanged:)
        name:YTKACEDownloadInfoDidChangeNotification object:nil];
    __weak YTKACEAudioPlayerController *weakSelf = self;
    self.timeObserver = [self.session.player addPeriodicTimeObserverForInterval:
        CMTimeMakeWithSeconds(0.5, 600) queue:dispatch_get_main_queue()
        usingBlock:^(__unused CMTime time) { [weakSelf refreshTime]; }];
    [self refresh];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self applyTheme];
    // First appearance / expanding from the mini bar starts playback;
    // later appearances must not un-pause what the user paused.
    if (!self.hasAppeared || (self.expandFromMini && !self.didExpand)) {
        [self.session play];
    }
    self.hasAppeared = YES;
    if (self.expandFromMini && !self.didExpand) {
        [self.view layoutIfNeeded];
        [self applyMorphProgress:1.0];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.expandFromMini && !self.didExpand) {
        self.didExpand = YES;
        [UIView animateWithDuration:0.65 delay:0.0
            usingSpringWithDamping:0.88 initialSpringVelocity:0.3
            options:UIViewAnimationOptionAllowUserInteraction |
                UIViewAnimationOptionBeginFromCurrentState
            animations:^{ [self applyMorphProgress:0.0]; }
            completion:nil];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection == nil ||
        [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self applyTheme];
    }
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (self.timeObserver != nil) {
        [self.session.player removeTimeObserver:self.timeObserver];
    }
}

- (BOOL)prefersStatusBarHidden { return NO; }

- (UIButton *)symbolButton:(NSString *)symbol size:(CGFloat)size action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:size
            weight:UIImageSymbolWeightSemibold];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:configuration]
        forState:UIControlStateNormal];
    button.tintColor = UIColor.labelColor;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UILabel *)timeLabel {
    UILabel *label = [UILabel new];
    label.font = [UIFont monospacedDigitSystemFontOfSize:11.0
        weight:UIFontWeightRegular];
    label.textColor = UIColor.secondaryLabelColor;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}

- (void)buildPlayer {
    self.backgroundView = [UIView new];
    self.backgroundView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.backgroundView];
    [NSLayoutConstraint activateConstraints:@[
        [self.backgroundView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.backgroundView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.backgroundView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.backgroundView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
    // Card that the full player morphs into (the mini bar) on swipe-down.
    self.morphCard = [UIView new];
    self.morphCard.layer.cornerRadius = 16.0;
    self.morphCard.layer.shadowColor = UIColor.blackColor.CGColor;
    self.morphCard.layer.shadowOpacity = 0.18;
    self.morphCard.layer.shadowRadius = 8.0;
    self.morphCard.layer.shadowOffset = CGSizeMake(0.0, 4.0);
    self.morphCard.alpha = 0.0;
    self.morphCard.userInteractionEnabled = NO;
    [self.view addSubview:self.morphCard];
    self.morphProgress = [UIView new];
    self.morphProgress.backgroundColor = UIColor.systemRedColor;
    self.morphProgress.layer.cornerRadius = 1.0;
    [self.morphCard addSubview:self.morphProgress];
    // Left-anchored snapshot labels for the morph. The real title/artist
    // are centre-aligned; shrinking those and handing off to the mini
    // bar's left-aligned labels made the song name flash centred, then
    // snap left. Snapshots are left-aligned from the start and their
    // left edge interpolates continuously into the mini-bar position.
    self.morphTitle = [UILabel new];
    self.morphTitle.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightBold];
    self.morphTitle.textColor = UIColor.whiteColor;
    self.morphTitle.textAlignment = NSTextAlignmentLeft;
    self.morphTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    self.morphTitle.numberOfLines = 1;
    self.morphTitle.alpha = 0.0;
    self.morphTitle.userInteractionEnabled = NO;
    [self.view addSubview:self.morphTitle];
    self.morphChannel = [UILabel new];
    self.morphChannel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    self.morphChannel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    self.morphChannel.textAlignment = NSTextAlignmentLeft;
    self.morphChannel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.morphChannel.numberOfLines = 1;
    self.morphChannel.alpha = 0.0;
    self.morphChannel.userInteractionEnabled = NO;
    [self.view addSubview:self.morphChannel];
    UIButton *minimize = [self symbolButton:@"chevron.down" size:17.0
        action:@selector(minimize)];
    UIButton *more = [self symbolButton:@"ellipsis" size:21.0
        action:@selector(showOptions)];
    self.lyricsButton = [self symbolButton:@"quote.bubble" size:19.0
        action:@selector(toggleLyrics)];
    self.lyricsButton.accessibilityLabel = YTKACELocalized(@"Lyrics");
    self.positionLabel = [UILabel new];
    self.positionLabel.textAlignment = NSTextAlignmentCenter;
    self.positionLabel.textColor = UIColor.secondaryLabelColor;
    self.positionLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    // Position label is centred on the screen itself, not in a stack
    // with unequal left/right buttons (that pushed it off-centre).
    UIView *top = [UIView new];
    top.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *topRight = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.lyricsButton, more
    ]];
    topRight.axis = UILayoutConstraintAxisHorizontal;
    topRight.alignment = UIStackViewAlignmentCenter;
    topRight.translatesAutoresizingMaskIntoConstraints = NO;
    minimize.translatesAutoresizingMaskIntoConstraints = NO;
    self.positionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [top addSubview:minimize];
    [top addSubview:self.positionLabel];
    [top addSubview:topRight];
    [NSLayoutConstraint activateConstraints:@[
        [minimize.leadingAnchor constraintEqualToAnchor:top.leadingAnchor],
        [minimize.centerYAnchor constraintEqualToAnchor:top.centerYAnchor],
        [self.positionLabel.centerXAnchor constraintEqualToAnchor:top.centerXAnchor],
        [self.positionLabel.centerYAnchor constraintEqualToAnchor:top.centerYAnchor],
        [self.positionLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:minimize.trailingAnchor constant:8.0],
        [self.positionLabel.trailingAnchor constraintLessThanOrEqualToAnchor:topRight.leadingAnchor constant:-8.0],
        [topRight.trailingAnchor constraintEqualToAnchor:top.trailingAnchor],
        [topRight.centerYAnchor constraintEqualToAnchor:top.centerYAnchor]
    ]];
    [minimize.widthAnchor constraintEqualToConstant:44.0].active = YES;
    [minimize.heightAnchor constraintEqualToConstant:44.0].active = YES;
    [more.widthAnchor constraintEqualToConstant:44.0].active = YES;
    [more.heightAnchor constraintEqualToConstant:44.0].active = YES;
    [self.lyricsButton.widthAnchor constraintEqualToConstant:44.0].active = YES;
    [self.lyricsButton.heightAnchor constraintEqualToConstant:44.0].active = YES;
    [self.view addSubview:top];
    self.topBar = top;

    self.artworkView = [UIImageView new];
    self.artworkView.contentMode = UIViewContentModeScaleAspectFill;
    self.artworkView.clipsToBounds = YES;
    self.artworkView.layer.cornerRadius = 9.0;
    self.artworkView.backgroundColor =
        YTKACEInterfaceSurfaceColor(self.traitCollection);
    self.artworkView.translatesAutoresizingMaskIntoConstraints = NO;
    self.artworkView.userInteractionEnabled = YES;
    // Double-tap the left/right half of the cover to seek -5s/+5s
    // (YouTube-style). A single tap does nothing; lyrics are the top
    // button only.
    UITapGestureRecognizer *coverDoubleTap =
        [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(coverDoubleTapped:)];
    coverDoubleTap.numberOfTapsRequired = 2;
    [self.artworkView addGestureRecognizer:coverDoubleTap];
    [self.view addSubview:self.artworkView];

    // Seek feedback, clipped inside the cover: a ripple expanding
    // from the tap point and the circular-arrow badge (ring with the
    // accumulated seconds number inside it, no caption).
    self.seekOverlayView = [UIView new];
    self.seekOverlayView.alpha = 0.0;
    self.seekOverlayView.userInteractionEnabled = NO;
    self.seekOverlayView.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.artworkView addSubview:self.seekOverlayView];
    self.seekRippleView = [UIView new];
    self.seekRippleView.backgroundColor =
        [UIColor colorWithWhite:1.0 alpha:0.14];
    self.seekRippleView.userInteractionEnabled = NO;
    [self.seekOverlayView addSubview:self.seekRippleView];
    // Small dark disc behind just the badge, so the white ring stays
    // readable on bright covers. Deliberately badge-sized only --
    // no wash over half the cover.
    self.seekShadeView = [UIView new];
    self.seekShadeView.backgroundColor =
        [UIColor colorWithWhite:0.0 alpha:0.38];
    self.seekShadeView.userInteractionEnabled = NO;
    [self.seekOverlayView addSubview:self.seekShadeView];
    self.seekIconView = [UIImageView new];
    self.seekIconView.tintColor = UIColor.whiteColor;
    self.seekIconView.contentMode = UIViewContentModeScaleAspectFit;
    self.seekIconView.userInteractionEnabled = NO;
    self.seekIconView.layer.shadowColor = UIColor.blackColor.CGColor;
    self.seekIconView.layer.shadowOpacity = 0.35;
    self.seekIconView.layer.shadowRadius = 6.0;
    self.seekIconView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    [self.seekOverlayView addSubview:self.seekIconView];
    self.titleLabel = [UILabel new];
    self.titleLabel.textColor = UIColor.labelColor;
    self.titleLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightBold];
    self.titleLabel.numberOfLines = 2;
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.titleLabel];
    self.channelLabel = [UILabel new];
    self.channelLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    self.channelLabel.textAlignment = NSTextAlignmentCenter;
    self.channelLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.channelLabel];

    self.slider = [UISlider new];
    YTKACEStyleAudioSlider(self.slider);
    self.slider.maximumTrackTintColor = UIColor.tertiaryLabelColor;
    self.slider.translatesAutoresizingMaskIntoConstraints = NO;
    [self.slider addTarget:self action:@selector(sliderStarted)
        forControlEvents:UIControlEventTouchDown];
    [self.slider addTarget:self action:@selector(sliderChanged)
        forControlEvents:UIControlEventValueChanged];
    [self.slider addTarget:self action:@selector(sliderEnded)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
            UIControlEventTouchCancel];
    [self.view addSubview:self.slider];
    self.elapsedLabel = [self timeLabel];
    self.durationLabel = [self timeLabel];
    self.durationLabel.textAlignment = NSTextAlignmentRight;
    [self.view addSubview:self.elapsedLabel];
    [self.view addSubview:self.durationLabel];

    self.repeatButton = [self symbolButton:@"repeat" size:19.0
        action:@selector(toggleRepeat)];
    self.previousButton = [self symbolButton:@"backward.end.fill" size:19.0
        action:@selector(previous)];
    UIButton *previous = self.previousButton;
    self.playButton = [self symbolButton:@"pause.fill" size:44.0
        action:@selector(togglePlayback)];
    self.nextButton = [self symbolButton:@"forward.end.fill" size:19.0
        action:@selector(next)];
    UIButton *next = self.nextButton;
    self.shuffleButton = [self symbolButton:@"shuffle" size:19.0
        action:@selector(shuffleQueue)];
    UIButton *shuffle = self.shuffleButton;
    UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.repeatButton, previous, self.playButton, next, shuffle
    ]];
    controls.axis = UILayoutConstraintAxisHorizontal;
    controls.alignment = UIStackViewAlignmentCenter;
    controls.distribution = UIStackViewDistributionEqualSpacing;
    controls.translatesAutoresizingMaskIntoConstraints = NO;
    for (UIButton *button in @[self.repeatButton, previous, next, shuffle]) {
        [button.widthAnchor constraintEqualToConstant:44.0].active = YES;
        [button.heightAnchor constraintEqualToConstant:44.0].active = YES;
    }
    [self.playButton.widthAnchor constraintEqualToConstant:72.0].active = YES;
    [self.playButton.heightAnchor constraintEqualToConstant:72.0].active = YES;
    [self.view addSubview:controls];
    self.controlsView = controls;

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *artworkWidth = [self.artworkView.widthAnchor
        constraintEqualToAnchor:safe.widthAnchor constant:-72.0];
    artworkWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4.0],
        [top.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16.0],
        [top.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16.0],
        [top.heightAnchor constraintEqualToConstant:44.0],
        [self.artworkView.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:12.0],
        [self.artworkView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        artworkWidth,
        [self.artworkView.widthAnchor constraintLessThanOrEqualToConstant:360.0],
        [self.artworkView.heightAnchor constraintEqualToAnchor:self.artworkView.widthAnchor],
        [self.titleLabel.topAnchor constraintEqualToAnchor:self.artworkView.bottomAnchor constant:16.0],
        [self.titleLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24.0],
        [self.titleLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24.0],
        [self.channelLabel.topAnchor constraintEqualToAnchor:self.titleLabel.bottomAnchor constant:2.0],
        [self.channelLabel.leadingAnchor constraintEqualToAnchor:self.titleLabel.leadingAnchor],
        [self.channelLabel.trailingAnchor constraintEqualToAnchor:self.titleLabel.trailingAnchor],
        [self.slider.topAnchor constraintEqualToAnchor:self.channelLabel.bottomAnchor constant:10.0],
        // Inset by the thumb radius so thumb edges align with the
        // 24pt content column instead of sticking out past it.
        [self.slider.leadingAnchor constraintEqualToAnchor:self.titleLabel.leadingAnchor constant:7.0],
        [self.slider.trailingAnchor constraintEqualToAnchor:self.titleLabel.trailingAnchor constant:-7.0],
        [self.elapsedLabel.topAnchor constraintEqualToAnchor:self.slider.bottomAnchor constant:-2.0],
        [self.elapsedLabel.leadingAnchor constraintEqualToAnchor:self.titleLabel.leadingAnchor],
        [self.durationLabel.topAnchor constraintEqualToAnchor:self.slider.bottomAnchor constant:-2.0],
        [self.durationLabel.trailingAnchor constraintEqualToAnchor:self.titleLabel.trailingAnchor],
        [controls.topAnchor constraintEqualToAnchor:self.elapsedLabel.bottomAnchor constant:16.0],
        [controls.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24.0],
        [controls.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24.0],
        [controls.heightAnchor constraintEqualToConstant:76.0]
    ]];
}

- (void)buildLyrics {
    self.lyricLines = @[];
    self.currentLyricIndex = -1;
    self.lyricsPanel = [UIView new];
    self.lyricsPanel.layer.cornerRadius = 12.0;
    self.lyricsPanel.clipsToBounds = YES;
    self.lyricsPanel.alpha = 0.0;
    self.lyricsPanel.hidden = YES;
    self.lyricsPanel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.lyricsPanel];

    self.lyricsTable = [[UITableView alloc] initWithFrame:CGRectZero
        style:UITableViewStylePlain];
    self.lyricsTable.backgroundColor = UIColor.clearColor;
    self.lyricsTable.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.lyricsTable.dataSource = self;
    self.lyricsTable.delegate = self;
    self.lyricsTable.rowHeight = UITableViewAutomaticDimension;
    self.lyricsTable.estimatedRowHeight = 48.0;
    self.lyricsTable.showsVerticalScrollIndicator = NO;
    self.lyricsTable.contentInset = UIEdgeInsetsMake(60.0, 0.0, 60.0, 0.0);
    self.lyricsTable.contentInsetAdjustmentBehavior =
        UIScrollViewContentInsetAdjustmentNever;
    self.lyricsTable.translatesAutoresizingMaskIntoConstraints = NO;
    [self.lyricsTable registerClass:UITableViewCell.class
        forCellReuseIdentifier:@"YTKACELyricCell"];
    [self.lyricsPanel addSubview:self.lyricsTable];

    self.lyricsStatus = [UILabel new];
    self.lyricsStatus.textAlignment = NSTextAlignmentCenter;
    self.lyricsStatus.numberOfLines = 0;
    self.lyricsStatus.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightMedium];
    self.lyricsStatus.textColor = UIColor.secondaryLabelColor;
    self.lyricsStatus.translatesAutoresizingMaskIntoConstraints = NO;
    [self.lyricsPanel addSubview:self.lyricsStatus];

    self.romanEnabled = [YTKACEPreferenceObject(
        @"YTKACE.Preference.Downloads.RomanisedLyrics") boolValue];
    self.romanButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.romanButton setTitle:@"Aa" forState:UIControlStateNormal];
    self.romanButton.titleLabel.font =
        [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
    self.romanButton.accessibilityLabel =
        YTKACELocalized(@"Romanised lyrics");
    self.romanButton.layer.cornerRadius = 16.0;
    self.romanButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.romanButton addTarget:self action:@selector(toggleRomanised)
               forControlEvents:UIControlEventTouchUpInside];
    [self.lyricsPanel addSubview:self.romanButton];
    [self updateRomanButton];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    // Centre the WHOLE lyrics block in the player: a square panel (same
    // footprint as the cover) centred horizontally on the screen and
    // vertically in the region between the top bar and the slider,
    // instead of a tall panel pinned to the top of that region.
    UILayoutGuide *lyricsRegion = [UILayoutGuide new];
    [self.view addLayoutGuide:lyricsRegion];
    NSLayoutConstraint *panelWidth = [self.lyricsPanel.widthAnchor
        constraintEqualToAnchor:safe.widthAnchor constant:-48.0];
    panelWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [lyricsRegion.topAnchor constraintEqualToAnchor:self.topBar.bottomAnchor],
        [lyricsRegion.bottomAnchor constraintEqualToAnchor:self.slider.topAnchor],
        [lyricsRegion.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [lyricsRegion.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.lyricsPanel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.lyricsPanel.centerYAnchor constraintEqualToAnchor:lyricsRegion.centerYAnchor],
        panelWidth,
        [self.lyricsPanel.widthAnchor constraintLessThanOrEqualToAnchor:lyricsRegion.heightAnchor constant:-24.0],
        [self.lyricsPanel.heightAnchor constraintEqualToAnchor:self.lyricsPanel.widthAnchor],
        [self.lyricsTable.topAnchor constraintEqualToAnchor:self.lyricsPanel.topAnchor],
        [self.lyricsTable.leadingAnchor constraintEqualToAnchor:self.lyricsPanel.leadingAnchor],
        [self.lyricsTable.trailingAnchor constraintEqualToAnchor:self.lyricsPanel.trailingAnchor],
        [self.lyricsTable.bottomAnchor constraintEqualToAnchor:self.lyricsPanel.bottomAnchor],
        [self.lyricsStatus.centerYAnchor constraintEqualToAnchor:self.lyricsPanel.centerYAnchor],
        [self.lyricsStatus.leadingAnchor constraintEqualToAnchor:self.lyricsPanel.leadingAnchor constant:24.0],
        [self.lyricsStatus.trailingAnchor constraintEqualToAnchor:self.lyricsPanel.trailingAnchor constant:-24.0],
        [self.romanButton.topAnchor constraintEqualToAnchor:self.lyricsPanel.topAnchor constant:8.0],
        [self.romanButton.trailingAnchor constraintEqualToAnchor:self.lyricsPanel.trailingAnchor constant:-8.0],
        [self.romanButton.widthAnchor constraintEqualToConstant:40.0],
        [self.romanButton.heightAnchor constraintEqualToConstant:32.0]
    ]];
}

- (void)updateRomanButton {
    self.romanButton.backgroundColor = self.romanEnabled
        ? UIColor.systemRedColor : UIColor.tertiarySystemFillColor;
    [self.romanButton setTitleColor:self.romanEnabled
        ? UIColor.whiteColor : UIColor.labelColor
        forState:UIControlStateNormal];
}

- (void)toggleRomanised {
    self.romanEnabled = !self.romanEnabled;
    YTKACESetPreferenceObject(
        @"YTKACE.Preference.Downloads.RomanisedLyrics",
        @(self.romanEnabled));
    [self updateRomanButton];
    [self.lyricsTable reloadData];
    [self centreLyricRow:self.currentLyricIndex animated:NO];
}

- (NSString *)displayLyricText:(NSString *)text {
    if (!self.romanEnabled) return text;
    // Aa on: English letters only, replacing the original line.
    // Aa off (above): original script. Lines with nothing to
    // romanise keep their original text either way.
    NSString *roman = YTKACERomanisedLyrics(text);
    return roman.length != 0 ? roman : text;
}

- (void)toggleLyrics {
    self.lyricsVisible = !self.lyricsVisible;
    self.lyricsButton.tintColor = self.lyricsVisible
        ? UIColor.systemRedColor : UIColor.labelColor;
    if (self.lyricsVisible) {
        self.lyricsPanel.hidden = NO;
        [self loadLyricsIfNeeded];
    }
    [UIView animateWithDuration:0.25 animations:^{
        self.lyricsPanel.alpha = self.lyricsVisible ? 1.0 : 0.0;
        self.artworkView.alpha = self.lyricsVisible ? 0.0 : 1.0;
        self.titleLabel.alpha = self.lyricsVisible ? 0.0 : 1.0;
        self.channelLabel.alpha = self.lyricsVisible ? 0.0 : 1.0;
    } completion:^(__unused BOOL finished) {
        if (!self.lyricsVisible) self.lyricsPanel.hidden = YES;
    }];
}

- (void)loadLyricsIfNeeded {
    NSURL *URL = self.session.currentURL;
    if (URL == nil || [URL isEqual:self.lyricsURL]) return;
    self.lyricsURL = URL;
    self.lyricLines = @[];
    self.currentLyricIndex = -1;
    [self.lyricsTable reloadData];
    self.lyricsStatus.text = YTKACELocalized(@"Loading lyrics…");
    self.lyricsStatus.hidden = NO;
    NSTimeInterval duration =
        CMTimeGetSeconds(self.session.player.currentItem.duration);
    if (!isfinite(duration) || duration < 0.0) duration = 0.0;
    __weak YTKACEAudioPlayerController *weakSelf = self;
    // Old downloads have no stored metadata: parse filename + channel
    // (strips "- Topic", "(Official Video)", splits "Artist - Title")
    // instead of searching LRCLIB with the raw filename.
    NSDictionary *parsed = YTKACECleanMusicMetadata(
        URL.lastPathComponent.stringByDeletingPathExtension,
        YTKACEStoredChannelName(URL));
    NSString *lyricsTitle = YTKACEStoredMusicMetadata(URL)[@"title"] ?: parsed[@"title"];
    NSString *lyricsArtist = YTKACEStoredMusicMetadata(URL)[@"artist"] ?: parsed[@"artist"];
    YTKACEFetchLyrics(lyricsTitle.length != 0 ? lyricsTitle : YTKACEMusicTitleForURL(URL),
                      lyricsArtist,
                      YTKACEMusicAlbumForURL(URL), duration,
        ^(NSDictionary *lyrics) {
            YTKACEAudioPlayerController *self = weakSelf;
            if (self == nil || ![URL isEqual:self.lyricsURL]) return;
            if (lyrics == nil) {
                self.lyricsStatus.text =
                    YTKACELocalized(@"No lyrics found for this song.");
                self.lyricsStatus.hidden = NO;
                return;
            }
            if ([lyrics[@"instrumental"] boolValue] &&
                lyrics[@"synced"] == nil && lyrics[@"plain"] == nil) {
                self.lyricsStatus.text = YTKACELocalized(@"Instrumental");
                self.lyricsStatus.hidden = NO;
                return;
            }
            self.lyricLines = YTKACEParseLyrics(lyrics);
            self.lyricsStatus.hidden = self.lyricLines.count != 0;
            if (self.lyricLines.count == 0) {
                self.lyricsStatus.text =
                    YTKACELocalized(@"No lyrics found for this song.");
            }
            [self.lyricsTable reloadData];
            [self updateCurrentLyric];
        });
}

- (void)updateCurrentLyric {
    if (!self.lyricsVisible || self.lyricLines.count == 0) return;
    NSTimeInterval current = CMTimeGetSeconds(self.session.player.currentTime);
    if (!isfinite(current)) current = 0.0;
    NSInteger index = -1;
    for (NSInteger i = 0; i < (NSInteger)self.lyricLines.count; i++) {
        double time = [self.lyricLines[(NSUInteger)i][@"time"] doubleValue];
        if (time < 0.0) return; // plain lyrics: nothing to highlight
        if (time <= current) index = i;
        else break;
    }
    if (index == self.currentLyricIndex) {
        [self centreLyricRow:index animated:NO];
        return;
    }
    NSInteger previous = self.currentLyricIndex;
    self.currentLyricIndex = index;
    NSMutableArray<NSIndexPath *> *rows = [NSMutableArray array];
    if (previous >= 0) {
        [rows addObject:[NSIndexPath indexPathForRow:previous inSection:0]];
    }
    if (index >= 0) {
        [rows addObject:[NSIndexPath indexPathForRow:index inSection:0]];
    }
    // Restyle visible cells in place: reloading rows while scrolling
    // made the old/new current lines overlap for a few frames.
    for (NSIndexPath *path in rows) {
        UITableViewCell *cell = [self.lyricsTable cellForRowAtIndexPath:path];
        if (cell != nil) [self styleLyricCell:cell current:path.row == index];
    }
    [self centreLyricRow:index animated:YES];
}

// Put the row's exact centre on the panel's exact centre. Computed from
// the row rect directly (not scrollToRow middle, whose result shifts
// with content insets / estimated heights), and only moved when it is
// actually off-centre, so the 0.5s timer cannot jitter the scroll.
- (void)centreLyricRow:(NSInteger)index animated:(BOOL)animated {
    if (index < 0 || self.lyricsTable.dragging ||
        self.lyricsTable.decelerating) return;
    NSIndexPath *path = [NSIndexPath indexPathForRow:index inSection:0];
    CGRect row = [self.lyricsTable rectForRowAtIndexPath:path];
    if (CGRectIsEmpty(row)) return;
    CGFloat target = CGRectGetMidY(row) -
        CGRectGetHeight(self.lyricsTable.bounds) * 0.5;
    CGFloat minOffset = -self.lyricsTable.contentInset.top;
    CGFloat maxOffset = MAX(minOffset,
        self.lyricsTable.contentSize.height +
        self.lyricsTable.contentInset.bottom -
        CGRectGetHeight(self.lyricsTable.bounds));
    target = MIN(MAX(target, minOffset), maxOffset);
    if (fabs(self.lyricsTable.contentOffset.y - target) > 1.0) {
        [self.lyricsTable setContentOffset:CGPointMake(0.0, target)
                                  animated:animated];
    }
}

- (void)buildQueue {
    self.queuePanel = [UIView new];
    self.queuePanel.layer.cornerRadius = 16.0;
    self.queuePanel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    self.queuePanel.layer.shadowColor = UIColor.blackColor.CGColor;
    self.queuePanel.layer.shadowOpacity = 0.16;
    self.queuePanel.layer.shadowRadius = 14.0;
    self.queuePanel.layer.shadowOffset = CGSizeMake(0.0, -2.0);
    self.queuePanel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.queuePanel];

    UIView *content = [UIView new];
    content.clipsToBounds = YES;
    content.layer.cornerRadius = 16.0;
    content.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [self.queuePanel addSubview:content];

    self.queueHeader = [UIView new];
    self.queueHeader.translatesAutoresizingMaskIntoConstraints = NO;
    [self.queueHeader addGestureRecognizer:[[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(toggleQueue)]];
    [self.queueHeader addGestureRecognizer:[[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(headerPanned:)]];
    [content addSubview:self.queueHeader];

    self.grabber = [UIView new];
    self.grabber.backgroundColor = UIColor.tertiaryLabelColor;
    self.grabber.layer.cornerRadius = 2.5;
    self.grabber.translatesAutoresizingMaskIntoConstraints = NO;
    [self.queueHeader addSubview:self.grabber];

    self.queueTitle = [UILabel new];
    self.queueTitle.text = YTKACELocalized(@"Your Queue");
    self.queueTitle.textColor = UIColor.labelColor;
    self.queueTitle.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    self.queueSubtitle = [UILabel new];
    self.queueSubtitle.textColor = UIColor.secondaryLabelColor;
    self.queueSubtitle.font = [UIFont systemFontOfSize:12.0];
    UIStackView *titles = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.queueTitle, self.queueSubtitle
    ]];
    titles.axis = UILayoutConstraintAxisVertical;
    titles.spacing = 1.0;
    titles.userInteractionEnabled = NO;
    titles.translatesAutoresizingMaskIntoConstraints = NO;
    [self.queueHeader addSubview:titles];

    self.miniRow = [UIView new];
    self.miniRow.clipsToBounds = YES;
    self.miniRow.alpha = 0.0;
    self.miniRow.translatesAutoresizingMaskIntoConstraints = NO;
    [self.miniRow addGestureRecognizer:[[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(collapseQueue)]];
    [content addSubview:self.miniRow];
    self.miniArtwork = [UIImageView new];
    self.miniArtwork.contentMode = UIViewContentModeScaleAspectFill;
    self.miniArtwork.clipsToBounds = YES;
    self.miniArtwork.layer.cornerRadius = 6.0;
    self.miniArtwork.tintColor = UIColor.systemGrayColor;
    self.miniTitle = [UILabel new];
    self.miniTitle.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    self.miniTitle.textColor = UIColor.labelColor;
    self.miniChannel = [UILabel new];
    self.miniChannel.font = [UIFont systemFontOfSize:12.0];
    self.miniChannel.textColor = UIColor.secondaryLabelColor;
    UIStackView *miniLabels = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.miniTitle, self.miniChannel
    ]];
    miniLabels.axis = UILayoutConstraintAxisVertical;
    miniLabels.spacing = 1.0;
    self.miniPlay = [self symbolButton:@"pause.fill" size:20.0 action:@selector(togglePlayback)];
    UIButton *miniNext = [self symbolButton:@"forward.end.fill" size:17.0 action:@selector(next)];
    for (UIView *view in @[self.miniArtwork, miniLabels, self.miniPlay, miniNext]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.miniRow addSubview:view];
    }

    self.queueTable = [[UITableView alloc] initWithFrame:CGRectZero
        style:UITableViewStylePlain];
    self.queueTable.backgroundColor = UIColor.clearColor;
    self.queueTable.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.queueTable.rowHeight = 60.0;
    self.queueTable.dataSource = self;
    self.queueTable.delegate = self;
    self.queueTable.allowsSelectionDuringEditing = YES;
    self.queueTable.showsVerticalScrollIndicator = NO;
    self.queueTable.translatesAutoresizingMaskIntoConstraints = NO;
    [self.queueTable registerClass:YTKACEQueueCell.class forCellReuseIdentifier:@"YTKACEAudioQueueCell"];
    [self.queueTable setEditing:YES animated:NO];
    [self.queueTable.panGestureRecognizer addTarget:self action:@selector(tablePanned:)];
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(queuePressed:)];
    [self.queueTable addGestureRecognizer:press];
    [content addSubview:self.queueTable];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.queueHeight = [self.queuePanel.heightAnchor constraintEqualToConstant:60.0];
    self.miniHeight = [self.miniRow.heightAnchor constraintEqualToConstant:0.0];
    [NSLayoutConstraint activateConstraints:@[
        [self.queuePanel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.queuePanel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.queuePanel.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        self.queueHeight,
        [content.topAnchor constraintEqualToAnchor:self.queuePanel.topAnchor],
        [content.leadingAnchor constraintEqualToAnchor:self.queuePanel.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:self.queuePanel.trailingAnchor],
        [content.bottomAnchor constraintEqualToAnchor:self.queuePanel.bottomAnchor],
        [self.queueHeader.topAnchor constraintEqualToAnchor:content.topAnchor],
        [self.queueHeader.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.queueHeader.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.queueHeader.heightAnchor constraintEqualToConstant:56.0],
        [self.grabber.topAnchor constraintEqualToAnchor:self.queueHeader.topAnchor constant:6.0],
        [self.grabber.centerXAnchor constraintEqualToAnchor:self.queueHeader.centerXAnchor],
        [self.grabber.widthAnchor constraintEqualToConstant:36.0],
        [self.grabber.heightAnchor constraintEqualToConstant:5.0],
        [titles.leadingAnchor constraintEqualToAnchor:self.queueHeader.leadingAnchor constant:20.0],
        [titles.trailingAnchor constraintLessThanOrEqualToAnchor:self.queueHeader.trailingAnchor constant:-20.0],
        [titles.centerYAnchor constraintEqualToAnchor:self.queueHeader.centerYAnchor constant:4.0],
        [self.miniRow.topAnchor constraintEqualToAnchor:self.queueHeader.bottomAnchor],
        [self.miniRow.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.miniRow.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        self.miniHeight,
        [self.miniArtwork.leadingAnchor constraintEqualToAnchor:self.miniRow.leadingAnchor constant:16.0],
        [self.miniArtwork.topAnchor constraintEqualToAnchor:self.miniRow.topAnchor constant:4.0],
        [self.miniArtwork.widthAnchor constraintEqualToConstant:48.0],
        [self.miniArtwork.heightAnchor constraintEqualToConstant:48.0],
        [miniLabels.leadingAnchor constraintEqualToAnchor:self.miniArtwork.trailingAnchor constant:12.0],
        [miniLabels.centerYAnchor constraintEqualToAnchor:self.miniArtwork.centerYAnchor],
        [miniLabels.trailingAnchor constraintLessThanOrEqualToAnchor:self.miniPlay.leadingAnchor constant:-8.0],
        [self.miniPlay.centerYAnchor constraintEqualToAnchor:self.miniArtwork.centerYAnchor],
        [self.miniPlay.widthAnchor constraintEqualToConstant:44.0],
        [self.miniPlay.heightAnchor constraintEqualToConstant:44.0],
        [miniNext.leadingAnchor constraintEqualToAnchor:self.miniPlay.trailingAnchor],
        [miniNext.trailingAnchor constraintEqualToAnchor:self.miniRow.trailingAnchor constant:-8.0],
        [miniNext.centerYAnchor constraintEqualToAnchor:self.miniArtwork.centerYAnchor],
        [miniNext.widthAnchor constraintEqualToConstant:44.0],
        [miniNext.heightAnchor constraintEqualToConstant:44.0],
        [self.queueTable.topAnchor constraintEqualToAnchor:self.miniRow.bottomAnchor],
        [self.queueTable.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.queueTable.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.queueTable.bottomAnchor constraintEqualToAnchor:content.bottomAnchor]
    ]];
}

- (UIView *)optionRow:(NSString *)symbol title:(NSString *)title
                detail:(UILabel **)detail action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tintColor = UIColor.labelColor;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:19.0
            weight:UIImageSymbolWeightRegular];
    UIImage *image = [UIImage systemImageNamed:symbol
                             withConfiguration:configuration];
    UIImageView *icon = [[UIImageView alloc] initWithImage:image];
    icon.tintColor = UIColor.labelColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UILabel *name = [UILabel new];
    name.text = title;
    name.textColor = UIColor.labelColor;
    name.font = [UIFont systemFontOfSize:15.0];
    UILabel *value = [UILabel new];
    value.textColor = UIColor.secondaryLabelColor;
    value.font = [UIFont systemFontOfSize:15.0];
    value.textAlignment = NSTextAlignmentRight;
    value.lineBreakMode = NSLineBreakByTruncatingTail;
    if (detail != NULL) *detail = value;
    UIView *spacer = [UIView new];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[
        icon, name, spacer, value
    ]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 14.0;
    row.alignment = UIStackViewAlignmentCenter;
    row.userInteractionEnabled = NO;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [icon.widthAnchor constraintEqualToConstant:26.0].active = YES;
    [icon.heightAnchor constraintEqualToConstant:26.0].active = YES;
    [name setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh
                                          forAxis:UILayoutConstraintAxisHorizontal];
    [value setContentHuggingPriority:UILayoutPriorityRequired
                             forAxis:UILayoutConstraintAxisHorizontal];
    [value setContentCompressionResistancePriority:UILayoutPriorityRequired
                                            forAxis:UILayoutConstraintAxisHorizontal];
    [button addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:15.0],
        [row.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-15.0],
        [row.topAnchor constraintEqualToAnchor:button.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:button.bottomAnchor]
    ]];
    return button;
}

- (void)buildOptions {
    self.optionsView = [UIView new];
    self.optionsView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.58];
    self.optionsView.hidden = YES;
    self.optionsView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.optionsView];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(hideOptions)];
    tap.delegate = self;
    [self.optionsView addGestureRecognizer:tap];

    self.optionsCard = [UIView new];
    self.optionsCard.backgroundColor =
        YTKACEInterfaceSurfaceColor(self.traitCollection);
    self.optionsCard.layer.cornerRadius = 12.0;
    self.optionsCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.optionsView addSubview:self.optionsCard];
    UILabel *handle = [UILabel new];
    handle.text = YTKACELocalized(@"━");
    handle.textColor = UIColor.tertiaryLabelColor;
    handle.textAlignment = NSTextAlignmentCenter;
    handle.translatesAutoresizingMaskIntoConstraints = NO;
    [self.optionsCard addSubview:handle];
    UIStackView *rows = [UIStackView new];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.distribution = UIStackViewDistributionFillEqually;
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *speedDetail = nil;
    UILabel *sleepDetail = nil;
    UILabel *autoplayDetail = nil;
    [rows addArrangedSubview:[self optionRow:@"speedometer"
        title:@"Playback Speed" detail:&speedDetail action:@selector(selectSpeed)]];
    [rows addArrangedSubview:[self optionRow:@"moon.zzz.fill"
        title:@"Sleep Timer" detail:&sleepDetail action:@selector(selectSleep)]];
    [rows addArrangedSubview:[self optionRow:@"forward.end.fill"
        title:@"AutoPlay" detail:&autoplayDetail action:@selector(toggleAutoplay)]];
    self.speedDetail = speedDetail;
    self.sleepDetail = sleepDetail;
    self.autoplayDetail = autoplayDetail;
    [rows addArrangedSubview:[self optionRow:@"list.bullet"
        title:@"Play Next" detail:NULL action:@selector(next)]];
    [rows addArrangedSubview:[self optionRow:@"xmark"
        title:@"Close" detail:NULL action:@selector(hideOptions)]];
    [self.optionsCard addSubview:rows];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.optionsView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.optionsView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.optionsView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.optionsView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.optionsCard.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:7.0],
        [self.optionsCard.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-7.0],
        [self.optionsCard.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-7.0],
        [self.optionsCard.heightAnchor constraintEqualToConstant:286.0],
        [handle.topAnchor constraintEqualToAnchor:self.optionsCard.topAnchor constant:2.0],
        [handle.centerXAnchor constraintEqualToAnchor:self.optionsCard.centerXAnchor],
        [handle.heightAnchor constraintEqualToConstant:20.0],
        [rows.topAnchor constraintEqualToAnchor:handle.bottomAnchor],
        [rows.leadingAnchor constraintEqualToAnchor:self.optionsCard.leadingAnchor],
        [rows.trailingAnchor constraintEqualToAnchor:self.optionsCard.trailingAnchor],
        [rows.bottomAnchor constraintEqualToAnchor:self.optionsCard.bottomAnchor constant:-5.0]
    ]];
}

- (void)playbackChanged:(NSNotification *)notification {
    (void)notification;
    [self refresh];
}

- (void)updateCoverTintWithArtwork:(UIImage *)artwork {
    // Cheap average colour: draw the cover into 1x1, darken it so
    // white text stays readable. No blur, fine on iPhone 11.
    UIColor *tint = nil;
    if (artwork != nil && artwork.size.width > 0.0) {
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
            initWithSize:CGSizeMake(1.0, 1.0)];
        UIImage *pixel = [renderer imageWithActions:
            ^(__unused UIGraphicsImageRendererContext *context) {
            [artwork drawInRect:CGRectMake(0.0, 0.0, 1.0, 1.0)];
        }];
        CGImageRef image = pixel.CGImage;
        if (image != NULL) {
            unsigned char bytes[4] = {0, 0, 0, 0};
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGContextRef context = CGBitmapContextCreate(bytes, 1, 1, 8, 4,
                space, kCGImageAlphaPremultipliedLast);
            if (context != NULL) {
                CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), image);
                CGContextRelease(context);
                CGFloat r = bytes[0] / 255.0, g = bytes[1] / 255.0;
                CGFloat b = bytes[2] / 255.0;
                // Darken toward black, keep the hue.
                tint = [UIColor colorWithRed:r * 0.38 green:g * 0.38
                                        blue:b * 0.38 alpha:1.0];
            }
            CGColorSpaceRelease(space);
        }
    }
    self.coverTint = tint;
    [UIView animateWithDuration:0.45 animations:^{
        self.backgroundView.backgroundColor = tint ?:
            YTKACEInterfaceBackgroundColor(self.traitCollection);
        self.lyricsPanel.backgroundColor = tint != nil
            ? [tint colorWithAlphaComponent:0.55]
            : YTKACEInterfaceSurfaceColor(self.traitCollection);
    }];
    BOOL tinted = tint != nil;
    self.titleLabel.textColor = tinted ? UIColor.whiteColor : UIColor.labelColor;
    self.channelLabel.textColor = tinted
        ? [UIColor colorWithWhite:1.0 alpha:0.72] : UIColor.secondaryLabelColor;
    self.positionLabel.textColor = tinted
        ? [UIColor colorWithWhite:1.0 alpha:0.72] : UIColor.secondaryLabelColor;
    self.elapsedLabel.textColor = self.positionLabel.textColor;
    self.durationLabel.textColor = self.positionLabel.textColor;
}

- (void)refresh {
    NSURL *URL = self.session.currentURL;
    self.titleLabel.text = URL == nil ? @"Audio" : YTKACEMusicTitleForURL(URL);
    self.channelLabel.text = URL == nil ? nil : YTKACEMusicArtistForURL(URL);
    if (![URL isEqual:self.artworkURL]) {
        self.artworkURL = URL;
        UIImage *artwork = URL == nil ? nil : YTKACEMediaArtworkImage(URL);
        self.artworkView.image = artwork ?: [UIImage systemImageNamed:@"music.note"];
        self.miniArtwork.image = self.artworkView.image;
        [self updateCoverTintWithArtwork:artwork];
    }
    self.artworkView.tintColor = UIColor.systemGrayColor;
    self.miniTitle.text = self.titleLabel.text;
    self.miniChannel.text = self.channelLabel.text;
    NSInteger nextIndex = self.session.currentIndex == NSNotFound ? NSNotFound : self.session.currentIndex + 1;
    NSArray<NSURL *> *playlist = self.session.playlist;
    self.queueSubtitle.text = nextIndex != NSNotFound && nextIndex < (NSInteger)playlist.count
        ? YTKACEMusicTitleForURL(playlist[(NSUInteger)nextIndex])
        : [NSString stringWithFormat:@"%lu", (unsigned long)playlist.count];
    NSInteger count = self.session.playlist.count;
    NSInteger index = self.session.currentIndex == NSNotFound
        ? 0 : self.session.currentIndex + 1;
    self.positionLabel.text = [NSString stringWithFormat:@"%ld / %ld",
        (long)index, (long)count];
    NSString *play = self.session.player.rate == 0.0f ? @"play.fill" : @"pause.fill";
    [self.playButton setImage:[UIImage systemImageNamed:play] forState:UIControlStateNormal];
    [self.miniPlay setImage:[UIImage systemImageNamed:play] forState:UIControlStateNormal];
    NSInteger repeatMode = self.session.repeatMode;
    [self.repeatButton setImage:[UIImage systemImageNamed:repeatMode == 2 ? @"repeat.1" : @"repeat"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19.0]]
                       forState:UIControlStateNormal];
    self.repeatButton.tintColor = repeatMode != 0 ? UIColor.systemRedColor : UIColor.labelColor;
    self.shuffleButton.tintColor = self.session.shuffleEnabled ? UIColor.systemRedColor : UIColor.labelColor;
    self.speedDetail.text = [NSString stringWithFormat:@"· %.2gx",
        self.session.playbackRate];
    if (self.session.pauseAtEnd) {
        self.sleepDetail.text = YTKACELocalized(@"· End of track");
    } else if (self.session.sleepMinutes > 0) {
        self.sleepDetail.text = [NSString stringWithFormat:@"· %ldm",
            (long)self.session.sleepMinutes];
    } else {
        self.sleepDetail.text = YTKACELocalized(@"· Off");
    }
    self.autoplayDetail.text = self.session.autoplayEnabled ? @"· On" : @"· Off";
    [self.queueTable reloadData];
    if (self.lyricsVisible) [self loadLyricsIfNeeded];
    [self refreshTime];
}

- (void)refreshTime {
    NSTimeInterval current = CMTimeGetSeconds(self.session.player.currentTime);
    NSTimeInterval duration = CMTimeGetSeconds(self.session.player.currentItem.duration);
    if (!isfinite(current)) current = 0.0;
    if (!isfinite(duration) || duration < 0.0) duration = 0.0;
    if (!self.scrubbing) {
        self.slider.maximumValue = MAX(duration, 1.0);
        self.slider.value = MIN(current, self.slider.maximumValue);
    }
    self.elapsedLabel.text = YTKACEAudioTime(current);
    self.durationLabel.text = YTKACEAudioTime(duration);
    [self updateCurrentLyric];
}

- (void)togglePlayback { [self.session togglePlayback]; [self refresh]; }
- (void)previous { [self.session playPrevious]; [self refresh]; }
- (void)next { [self.session playNext]; [self hideOptions]; [self refresh]; }
- (void)toggleRepeat { [self.session cycleRepeatMode]; [self refresh]; }

- (void)sliderStarted { self.scrubbing = YES; }
- (void)sliderChanged { self.elapsedLabel.text = YTKACEAudioTime(self.slider.value); }
- (void)sliderEnded {
    self.scrubbing = NO;
    [self.session.player seekToTime:CMTimeMakeWithSeconds(self.slider.value, 600)
        toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
}

- (CGFloat)queueHeightForState:(NSInteger)state {
    CGFloat height = CGRectGetHeight(self.view.bounds);
    CGFloat collapsed = 60.0 + self.view.safeAreaInsets.bottom;
    CGFloat full = MAX(height - CGRectGetMaxY(self.topBar.frame) - 6.0, collapsed);
    if (state <= 0) return collapsed;
    if (state >= 2) return full;
    CGFloat below = height - CGRectGetMaxY(self.controlsView.frame) - 8.0;
    CGFloat half = below >= 220.0 ? below : height * 0.46;
    return MIN(MAX(half, collapsed + 80.0), full);
}

- (void)updateQueueProgress {
    CGFloat collapsed = [self queueHeightForState:0];
    CGFloat half = [self queueHeightForState:1];
    CGFloat full = [self queueHeightForState:2];
    CGFloat height = self.queueHeight.constant;
    CGFloat expand = full - half > 1.0 ? (height - half) / (full - half) : 0.0;
    expand = MIN(MAX(expand, 0.0), 1.0);
    CGFloat peek = half - collapsed > 1.0 ? (half - height) / (half - collapsed) : 1.0;
    peek = MIN(MAX(peek, 0.0), 1.0);
    self.miniHeight.constant = 60.0 * expand;
    self.miniRow.alpha = expand;
    self.queueSubtitle.alpha = peek;
}

- (void)setQueueState:(NSInteger)state velocity:(CGFloat)velocity {
    self.queueState = MIN(MAX(state, 0), 2);
    self.queueHeight.constant = [self queueHeightForState:self.queueState];
    self.queueTable.showsVerticalScrollIndicator = self.queueState == 2;
    [self updateQueueProgress];
    CGFloat distance = fabs(self.queuePanel.bounds.size.height - self.queueHeight.constant);
    CGFloat spring = distance > 1.0 ? MIN(fabs(velocity) / distance, 8.0) : 0.0;
    [UIView animateWithDuration:0.42 delay:0.0 usingSpringWithDamping:0.86
        initialSpringVelocity:spring options:UIViewAnimationOptionAllowUserInteraction |
            UIViewAnimationOptionBeginFromCurrentState
        animations:^{ [self.view layoutIfNeeded]; } completion:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // Half-panel insets so the current lyric line can sit exactly in
    // the vertical centre, including the first and last lines.
    if (self.morphProgressValue <= 0.0) self.morphGeometryCached = NO;
    CGFloat lyricsHeight = CGRectGetHeight(self.lyricsTable.bounds);
    if (lyricsHeight > 0.0) {
        CGFloat inset = MAX(40.0, lyricsHeight * 0.5 - 28.0);
        if (fabs(self.lyricsTable.contentInset.top - inset) > 1.0) {
            self.lyricsTable.contentInset =
                UIEdgeInsetsMake(inset, 0.0, inset, 0.0);
        }
    }
    if (self.draggingQueue) return;
    CGFloat target = [self queueHeightForState:self.queueState];
    if (fabs(target - self.queueHeight.constant) > 0.5) {
        self.queueHeight.constant = target;
        [self updateQueueProgress];
    }
}

- (void)toggleQueue {
    [self setQueueState:self.queueState == 0 ? 1 : 0 velocity:0.0];
}

- (void)collapseQueue {
    [self setQueueState:0 velocity:0.0];
}

- (void)dragQueueTo:(CGFloat)translation {
    CGFloat low = [self queueHeightForState:0];
    CGFloat high = [self queueHeightForState:2];
    CGFloat height = self.dragStartHeight - translation;
    if (height > high) height = high + (height - high) * 0.2;
    if (height < low) height = low - (low - height) * 0.2;
    self.queueHeight.constant = height;
    [self updateQueueProgress];
}

- (void)finishQueueDrag:(CGFloat)velocity {
    self.draggingQueue = NO;
    CGFloat projected = self.queueHeight.constant - velocity * 0.18;
    NSInteger best = 0;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (NSInteger state = 0; state <= 2; state++) {
        CGFloat distance = fabs([self queueHeightForState:state] - projected);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = state;
        }
    }
    [self setQueueState:best velocity:velocity];
}

- (void)headerPanned:(UIPanGestureRecognizer *)pan {
    CGFloat translation = [pan translationInView:self.view].y;
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self.queuePanel.layer removeAllAnimations];
        self.draggingQueue = YES;
        self.dragStartHeight = self.queuePanel.bounds.size.height;
        self.queueHeight.constant = self.dragStartHeight;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        [self dragQueueTo:translation];
    } else if (pan.state != UIGestureRecognizerStatePossible) {
        [self finishQueueDrag:[pan velocityInView:self.view].y];
    }
}

- (void)tablePanned:(UIPanGestureRecognizer *)pan {
    UITableView *table = self.queueTable;
    CGFloat top = -table.adjustedContentInset.top;
    CGFloat translation = [pan translationInView:self.view].y;
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.tableDrivesQueue = NO;
        self.tablePanIgnored = NO;
        self.dragBaseline = translation;
        UIView *hit = [table hitTest:[pan locationInView:table] withEvent:nil];
        for (UIView *view = hit; view != nil && view != table; view = view.superview) {
            if ([NSStringFromClass(view.class) containsString:@"Reorder"]) {
                self.tablePanIgnored = YES;
                break;
            }
        }
    }
    if (self.tablePanIgnored) return;
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        if (!self.tableDrivesQueue) {
            BOOL atTop = table.contentOffset.y <= top + 0.5;
            BOOL pullingDown = translation > self.dragBaseline;
            if (self.queueState != 2 || (atTop && pullingDown)) {
                self.tableDrivesQueue = YES;
                self.draggingQueue = YES;
                self.dragBaseline = translation;
                self.dragStartHeight = self.queuePanel.bounds.size.height;
            } else {
                self.dragBaseline = MIN(self.dragBaseline, translation);
                return;
            }
        }
        [self dragQueueTo:translation - self.dragBaseline];
        table.contentOffset = CGPointMake(table.contentOffset.x, top);
        return;
    }
    if (self.tableDrivesQueue && pan.state != UIGestureRecognizerStatePossible) {
        self.tableDrivesQueue = NO;
        [self finishQueueDrag:[pan velocityInView:self.view].y];
        table.contentOffset = CGPointMake(table.contentOffset.x, top);
    }
}

- (void)queuePressed:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *path = [self.queueTable indexPathForRowAtPoint:[press locationInView:self.queueTable]];
    NSArray<NSURL *> *playlist = self.session.playlist;
    if (path == nil || (NSUInteger)path.row >= playlist.count) return;
    NSURL *URL = playlist[(NSUInteger)path.row];
    if ([URL isEqual:self.session.currentURL]) return;
    __weak YTKACEAudioPlayerController *weakSelf = self;
    dispatch_block_t playNext = ^{
        YTKACEAudioPlayerController *strongSelf = weakSelf;
        NSMutableArray<NSURL *> *queue = [strongSelf.session.playlist mutableCopy];
        if (![queue containsObject:URL]) return;
        [queue removeObject:URL];
        NSUInteger current = strongSelf.session.currentURL == nil
            ? NSNotFound : [queue indexOfObject:strongSelf.session.currentURL];
        [queue insertObject:URL atIndex:current == NSNotFound ? 0 : current + 1];
        [strongSelf.session updatePlaylist:queue];
        [strongSelf refresh];
    };
    dispatch_block_t remove = ^{
        YTKACEAudioPlayerController *strongSelf = weakSelf;
        NSMutableArray<NSURL *> *queue = [strongSelf.session.playlist mutableCopy];
        [queue removeObject:URL];
        [strongSelf.session updatePlaylist:queue];
        [strongSelf refresh];
    };
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:17.0 weight:UIImageSymbolWeightRegular];
    YTKACEPresentNativeSheet(URL.lastPathComponent.stringByDeletingPathExtension, nil,
        [self.queueTable cellForRowAtIndexPath:path] ?: self.queueTable, @[
        @{@"title": YTKACELocalized(@"Play Next"),
          @"icon": [UIImage systemImageNamed:@"text.line.first.and.arrowtriangle.forward"
                            withConfiguration:configuration] ?: [UIImage new],
          @"handler": playNext},
        @{@"title": YTKACELocalized(@"Remove"),
          @"icon": [UIImage systemImageNamed:@"trash" withConfiguration:configuration] ?: [UIImage new],
          @"handler": remove}
    ]);
}

- (void)shuffleQueue {
    NSMutableArray<NSURL *> *queue = [self.session.playlist mutableCopy];
    for (NSInteger index = (NSInteger)queue.count - 1; index > 0; index--) {
        [queue exchangeObjectAtIndex:(NSUInteger)index
            withObjectAtIndex:(NSUInteger)arc4random_uniform((uint32_t)index + 1)];
    }
    self.session.shuffleEnabled = YES;
    [self.session updatePlaylist:queue];
    [self refresh];
}

- (void)showOptions {
    [self refresh];
    self.optionsView.hidden = NO;
    self.optionsView.alpha = 0.0;
    [UIView animateWithDuration:0.2 animations:^{ self.optionsView.alpha = 1.0; }];
}

- (void)hideOptions {
    if (self.optionsView.hidden) return;
    [UIView animateWithDuration:0.18 animations:^{ self.optionsView.alpha = 0.0; }
        completion:^(__unused BOOL finished) { self.optionsView.hidden = YES; }];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer.view == self.optionsView) {
        return ![touch.view isDescendantOfView:self.optionsCard];
    }
    if (![gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class] ||
        gestureRecognizer.view != self.view) {
        return YES;
    }
    UIView *hit = touch.view;
    // Never steal touches from controls, slider, or the queue sheet.
    for (UIView *view = hit; view != nil && view != self.view;
         view = view.superview) {
        if ([view isKindOfClass:UIControl.class] ||
            view == self.queuePanel || view == self.optionsView) {
            return NO;
        }
    }
    // In lyrics, only allow minimise-swipe when scrolled to the top,
    // so normal lyric scrolling still works.
    if (self.lyricsVisible && [hit isDescendantOfView:self.lyricsTable]) {
        CGFloat top = -self.lyricsTable.adjustedContentInset.top;
        return self.lyricsTable.contentOffset.y <= top + 1.0;
    }
    return YES;
}

- (void)selectSpeed {
    NSArray<NSNumber *> *speeds = @[
        @0.25, @0.5, @0.75, @1.0, @1.25, @1.5, @1.75,
        @2.0, @2.5, @3.0, @4.0, @5.0
    ];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSUInteger selected = 0;
    for (NSUInteger index = 0; index < speeds.count; index++) {
        NSNumber *speed = speeds[index];
        [titles addObject:[NSString stringWithFormat:@"%.2gx", speed.floatValue]];
        if (fabs(speed.floatValue - self.session.playbackRate) < 0.01) {
            selected = index;
        }
    }
    YTKACEPresentSelectionMenu(self, self.optionsCard, @"Playback Speed", titles,
        selected, ^(NSUInteger index) {
            self.session.playbackRate = speeds[index].floatValue;
            [self refresh];
        });
}

- (void)selectSleep {
    NSArray<NSString *> *titles = @[
        @"Off", @"End of track", @"15 Minutes", @"30 Minutes",
        @"45 Minutes", @"60 Minutes"
    ];
    NSArray<NSNumber *> *minutes = @[@0, @0, @15, @30, @45, @60];
    NSUInteger selected = self.session.pauseAtEnd ? 1 : 0;
    if (self.session.sleepMinutes > 0) {
        NSUInteger match = [minutes indexOfObject:@(self.session.sleepMinutes)];
        if (match != NSNotFound) selected = match;
    }
    YTKACEPresentSelectionMenu(self, self.optionsCard, @"Sleep Timer", titles,
        selected, ^(NSUInteger index) {
            self.session.pauseAtEnd = index == 1;
            [self.session setSleepMinutes:minutes[index].integerValue];
            [self refresh];
        });
}

- (void)toggleAutoplay {
    self.session.autoplayEnabled = !self.session.autoplayEnabled;
    [self refresh];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:
        (UIGestureRecognizer *)otherGestureRecognizer {
    (void)otherGestureRecognizer;
    return gestureRecognizer.view == self.view;
}


- (CGRect)miniBarTargetFrame {
    CGRect target = self.miniTargetFrame;
    if (CGRectIsEmpty(target) || CGRectIsNull(target)) {
        target = YTKACEMiniPlayerTargetFrame();
    }
    if (CGRectIsEmpty(target) || CGRectIsNull(target) ||
        CGRectGetWidth(target) < 100.0) {
        CGFloat width = CGRectGetWidth(self.view.bounds);
        CGFloat height = CGRectGetHeight(self.view.bounds);
        target = CGRectMake(10.0,
            height - self.view.safeAreaInsets.bottom - 65.0,
            width - 20.0, 58.0);
    }
    // Target is in window coordinates; player view fills the window.
    return target;
}

static CGFloat YTKACELerp(CGFloat from, CGFloat to, CGFloat t) {
    return from + (to - from) * t;
}

static CGAffineTransform YTKACEMorphTransform(CGPoint from, CGPoint to,
                                             CGFloat scale, CGFloat t) {
    CGAffineTransform transform = CGAffineTransformMakeTranslation(
        (to.x - from.x) * t, (to.y - from.y) * t);
    CGFloat applied = YTKACELerp(1.0, scale, t);
    return CGAffineTransformScale(transform, applied, applied);
}

// progress 0 = full player, 1 = collapsed into the mini bar.
// Cover/title/artist/prev/play/next shrink into the mini-bar frame
// while the background fades, revealing the real UI underneath.
- (void)cacheMorphGeometry {
    // Snapshot every frame/centre once, before the drag. applyMorphProgress
    // then only writes transforms/alphas: no layout passes, no
    // convertPoint, no frame churn during the gesture (60fps tracking).
    [self.view layoutIfNeeded];
    self.morphCachedTarget = [self miniBarTargetFrame];
    CGFloat columnTop = self.artworkView.center.y -
        CGRectGetHeight(self.artworkView.bounds) * 0.5;
    CGFloat columnBottom = self.controlsView.center.y +
        CGRectGetHeight(self.controlsView.bounds) * 0.5;
    self.morphCachedColumn = CGRectMake(
        self.view.bounds.size.width * 0.5 -
            CGRectGetWidth(self.titleLabel.bounds) * 0.5,
        columnTop,
        CGRectGetWidth(self.titleLabel.bounds),
        columnBottom - columnTop);
    self.morphCachedCoverFrom = self.lyricsVisible
        ? self.lyricsPanel.center : self.artworkView.center;
    self.morphCachedTitleFrom = self.titleLabel.center;
    self.morphCachedChannelFrom = self.channelLabel.center;
    NSMutableArray<NSValue *> *from = [NSMutableArray array];
    for (UIButton *button in @[self.previousButton, self.playButton,
                               self.nextButton]) {
        [from addObject:[NSValue valueWithCGPoint:
            [button.superview convertPoint:button.center toView:self.view]]];
    }
    self.morphCachedControlFrom = from;
    // Snapshot label bounds sized to the actual text (left-anchored).
    CGFloat columnWidth = CGRectGetWidth(self.titleLabel.bounds);
    CGSize titleSize = [self.titleLabel.text ?: @""
        sizeWithAttributes:@{NSFontAttributeName: self.morphTitle.font}];
    CGSize channelSize = [self.channelLabel.text ?: @""
        sizeWithAttributes:@{NSFontAttributeName: self.morphChannel.font}];
    self.morphTitle.text = self.titleLabel.text;
    self.morphChannel.text = self.channelLabel.text;
    // Cap snapshot widths so at final scale (0.7 / 0.8) neither label
    // extends past the mini bar's label area into the controls.
    CGFloat labelWidth = MAX(40.0,
        CGRectGetWidth(self.morphCachedTarget) - 61.0 - 132.0);
    self.morphTitle.bounds = CGRectMake(0.0, 0.0,
        MIN(MIN(MAX(titleSize.width, 1.0), columnWidth),
            labelWidth / 0.7), 24.0);
    self.morphTitle.center = self.morphCachedTitleFrom;
    self.morphChannel.bounds = CGRectMake(0.0, 0.0,
        MIN(MIN(MAX(channelSize.width, 1.0), columnWidth),
            labelWidth / 0.8), 19.0);
    self.morphChannel.center = self.morphCachedChannelFrom;
    // Morph card laid out once at mini-bar size; scaled by transform.
    self.morphCard.bounds = CGRectMake(0.0, 0.0,
        CGRectGetWidth(self.morphCachedTarget),
        CGRectGetHeight(self.morphCachedTarget));
    self.morphCard.center = CGPointMake(
        CGRectGetMidX(self.morphCachedColumn),
        CGRectGetMidY(self.morphCachedColumn));
    CGFloat ratio = self.slider.maximumValue > 0.0
        ? self.slider.value / self.slider.maximumValue : 0.0;
    self.morphProgress.frame = CGRectMake(8.0,
        CGRectGetHeight(self.morphCachedTarget) - 3.0,
        MAX(0.0, (CGRectGetWidth(self.morphCachedTarget) - 16.0) * ratio),
        2.0);
    self.morphGeometryCached = YES;
}

// progress 0 = full player, 1 = collapsed into the mini bar.
// Linear in progress: the gesture and the spring already provide the
// easing, smoothstep here double-eased and made tracking feel laggy.
- (void)applyMorphProgress:(CGFloat)progress {
    CGFloat p = MIN(MAX(progress, 0.0), 1.0);
    if (p > 0.0 && !self.morphGeometryCached) [self cacheMorphGeometry];
    self.morphProgressValue = p;
    CGFloat e = p;
    CGRect target = self.morphGeometryCached
        ? self.morphCachedTarget : [self miniBarTargetFrame];
    CGFloat fade = MAX(0.0, 1.0 - e * 1.7);
    // Crossfade real (centre-aligned) labels to left-anchored snapshots
    // in the first few percent, while they still overlap exactly.
    CGFloat snapshotAlpha = MIN(MAX(e / 0.08, 0.0), 1.0);

    // Keep the tinted background solid for the first half, then fade:
    // fading from frame one let the list + queue header ghost through
    // behind the still-large cover (glitch frames in Joshua's video).
    self.backgroundView.alpha = e < 0.5 ? 1.0 : 1.0 - (e - 0.5) * 2.0;
    self.topBar.alpha = fade;
    self.slider.alpha = fade;
    self.elapsedLabel.alpha = fade;
    self.durationLabel.alpha = fade;
    self.repeatButton.alpha = fade;
    self.shuffleButton.alpha = fade;
    self.queuePanel.alpha = MAX(0.0, 1.0 - e * 2.4);
    self.queuePanel.transform =
        CGAffineTransformMakeTranslation(0.0, e * 48.0);
    if (self.lyricsVisible) {
        self.lyricsPanel.alpha = fade;
        self.artworkView.alpha = e;
        self.titleLabel.alpha = 0.0;
        self.channelLabel.alpha = 0.0;
        self.morphTitle.alpha = e;
        self.morphChannel.alpha = e;
    } else {
        self.artworkView.alpha = 1.0;
        self.titleLabel.alpha = 1.0 - snapshotAlpha;
        self.channelLabel.alpha = 1.0 - snapshotAlpha;
        self.morphTitle.alpha = snapshotAlpha;
        self.morphChannel.alpha = snapshotAlpha;
    }

    if (!self.morphGeometryCached) {
        self.morphTitle.alpha = 0.0;
        self.morphChannel.alpha = 0.0;
        if (p <= 0.0) {
            self.view.transform = CGAffineTransformIdentity;
            self.queuePanel.transform = CGAffineTransformIdentity;
            self.artworkView.transform = CGAffineTransformIdentity;
            self.titleLabel.transform = CGAffineTransformIdentity;
            self.channelLabel.transform = CGAffineTransformIdentity;
            self.morphCard.alpha = 0.0;
            for (UIButton *button in @[self.previousButton,
                                       self.playButton, self.nextButton]) {
                button.transform = CGAffineTransformIdentity;
            }
            if (!self.lyricsVisible) {
                self.titleLabel.alpha = 1.0;
                self.channelLabel.alpha = 1.0;
            }
        }
        return;
    }

    CGRect column = self.morphCachedColumn;
    // Morph card: transform only (translate centre + non-uniform scale
    // from content column to mini bar).
    CGAffineTransform cardScale = CGAffineTransformMakeScale(
        YTKACELerp(CGRectGetWidth(column) / MAX(CGRectGetWidth(target), 1.0),
                   1.0, e),
        YTKACELerp(CGRectGetHeight(column) / MAX(CGRectGetHeight(target), 1.0),
                   1.0, e));
    CGAffineTransform cardMove = CGAffineTransformMakeTranslation(
        (CGRectGetMidX(target) - CGRectGetMidX(column)) * e,
        (CGRectGetMidY(target) - CGRectGetMidY(column)) * e);
    self.morphCard.transform = CGAffineTransformConcat(cardScale, cardMove);
    self.morphCard.alpha = MIN(1.0, e * 1.5);
    self.morphProgress.alpha = e;

    // Cover -> 44pt mini cover.
    CGPoint coverTo = CGPointMake(CGRectGetMinX(target) + 29.0,
                                  CGRectGetMidY(target));
    CGFloat coverScale = 44.0 / MAX(CGRectGetWidth(self.artworkView.bounds), 1.0);
    self.artworkView.transform = YTKACEMorphTransform(
        self.morphCachedCoverFrom, coverTo, coverScale, e);

    // Title/artist snapshots stay STACKED (title above artist) for the
    // whole morph: the artist centre is derived from the title centre
    // plus an enforced vertical gap, never interpolated on its own
    // path, so the two can never drift side-by-side or overlap.
    // Left edges travel continuously to the mini bar's left position;
    // final font sizes match the mini bar (14 semibold / 12) via scale
    // 20->14 and 15->12, so the handoff has no size/alignment jump.
    CGFloat titleScale = YTKACELerp(1.0, 0.7, e);
    CGFloat channelScale = YTKACELerp(1.0, 0.8, e);
    CGFloat endLeft = CGRectGetMinX(target) + 61.0;
    CGFloat titleStartLeft = self.morphCachedTitleFrom.x -
        CGRectGetWidth(self.morphTitle.bounds) * 0.5;
    CGFloat channelStartLeft = self.morphCachedChannelFrom.x -
        CGRectGetWidth(self.morphChannel.bounds) * 0.5;
    CGFloat titleLeft = YTKACELerp(titleStartLeft, endLeft, e);
    CGFloat channelLeft = YTKACELerp(channelStartLeft, endLeft, e);
    CGPoint titleCentre = CGPointMake(
        titleLeft + CGRectGetWidth(self.morphTitle.bounds) * titleScale * 0.5,
        YTKACELerp(self.morphCachedTitleFrom.y,
                   CGRectGetMinY(target) + 19.0, e));
    CGFloat startGap = self.morphCachedChannelFrom.y -
        self.morphCachedTitleFrom.y;
    CGFloat minGap = (CGRectGetHeight(self.morphTitle.bounds) * titleScale +
                      CGRectGetHeight(self.morphChannel.bounds) *
                          channelScale) * 0.5 + 1.0;
    CGFloat gap = MAX(YTKACELerp(startGap, 19.5, e), minGap);
    CGPoint channelCentre = CGPointMake(
        channelLeft +
            CGRectGetWidth(self.morphChannel.bounds) * channelScale * 0.5,
        titleCentre.y + gap);
    // Explicit scale-then-translate so the centre lands exactly where
    // computed (no scaled-translation ambiguity).
    self.morphTitle.transform = CGAffineTransformConcat(
        CGAffineTransformMakeScale(titleScale, titleScale),
        CGAffineTransformMakeTranslation(
            titleCentre.x - self.morphCachedTitleFrom.x,
            titleCentre.y - self.morphCachedTitleFrom.y));
    self.morphChannel.transform = CGAffineTransformConcat(
        CGAffineTransformMakeScale(channelScale, channelScale),
        CGAffineTransformMakeTranslation(
            channelCentre.x - self.morphCachedChannelFrom.x,
            channelCentre.y - self.morphCachedChannelFrom.y));
    // Real labels stay put under the crossfade (no transform), so
    // cancelling the swipe restores them with no jump.
    self.titleLabel.transform = CGAffineTransformIdentity;
    self.channelLabel.transform = CGAffineTransformIdentity;

    // Prev/play/next -> mini controls (cached start centres).
    struct { UIButton *button; CGFloat x; CGFloat scale; } controls[] = {
        {self.previousButton, CGRectGetMaxX(target) - 110.0, 1.0},
        {self.playButton, CGRectGetMaxX(target) - 66.0, 0.62},
        {self.nextButton, CGRectGetMaxX(target) - 22.0, 1.0},
    };
    for (NSUInteger i = 0; i < 3; i++) {
        CGPoint from = self.morphCachedControlFrom[i].CGPointValue;
        CGPoint to = CGPointMake(controls[i].x, CGRectGetMidY(target));
        controls[i].button.transform =
            YTKACEMorphTransform(from, to, controls[i].scale, e);
        controls[i].button.alpha = 1.0;
    }
    if (p <= 0.0) {
        self.view.transform = CGAffineTransformIdentity;
        self.queuePanel.transform = CGAffineTransformIdentity;
    }
}

- (void)resetDismissTransformAnimated:(BOOL)animated velocity:(CGFloat)velocity {
    if (!animated) {
        [self applyMorphProgress:0.0];
        self.dismissOffset = 0.0;
        return;
    }
    CGFloat distance = MAX(self.morphProgressValue, 0.05);
    CGFloat springVelocity = MIN(MAX(fabs(velocity) / 1200.0 / distance, 0.0), 2.0);
    [UIView animateWithDuration:0.58 delay:0.0
        usingSpringWithDamping:0.88 initialSpringVelocity:springVelocity
        options:UIViewAnimationOptionAllowUserInteraction |
            UIViewAnimationOptionBeginFromCurrentState
        animations:^{ [self applyMorphProgress:0.0]; }
        completion:^(__unused BOOL finished) {
            if (!self.dismissingPlayer) self.dismissOffset = 0.0;
        }];
}

// Cover double-tap seek, YouTube-style: double-tap the right half
// for +5s, the left half for -5s. Repeated double-taps while the
// feedback is up accumulate (10s, 15s, ...) like YouTube. A single
// tap does nothing. The feedback is a ripple expanding from the
// tap point, with a circular-arrow badge near the cover edge.
- (void)coverDoubleTapped:(UITapGestureRecognizer *)tap {
    if (self.dismissingPlayer || self.lyricsVisible) return;
    CGPoint point = [tap locationInView:self.artworkView];
    CGFloat width = CGRectGetWidth(self.artworkView.bounds);
    CGFloat height = CGRectGetHeight(self.artworkView.bounds);
    if (width <= 0.0 || height <= 0.0) return;
    CGFloat direction = point.x >= width * 0.5 ? 1.0 : -1.0;
    if (direction != self.seekDirection) {
        self.seekAccumulatedSeconds = 0;
        self.seekDirection = direction;
    }
    self.seekAccumulatedSeconds += 5;
    NSUInteger generation = ++self.seekFeedbackGeneration;

    NSTimeInterval current =
        CMTimeGetSeconds(self.session.player.currentTime);
    NSTimeInterval duration =
        CMTimeGetSeconds(self.session.player.currentItem.duration);
    if (!isfinite(current) || current < 0.0) current = 0.0;
    NSTimeInterval target = MAX(current + direction * 5.0, 0.0);
    if (isfinite(duration) && duration > 0.0) {
        target = MIN(target, MAX(duration - 0.25, 0.0));
    }
    [self.session.player seekToTime:CMTimeMakeWithSeconds(target, 600)
                    toleranceBefore:kCMTimeZero
                     toleranceAfter:kCMTimeZero];
    UIImpactFeedbackGenerator *haptic =
        [[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];
    [self refreshTime];

    // Lay the feedback out for this half/tap point. The badge sits
    // closer to the cover edge than the half's centre, vertically
    // centred on the cover.
    self.seekOverlayView.frame = self.artworkView.bounds;
    CGFloat badgeCentreX = width * (direction > 0.0 ? 0.82 : 0.18);
    CGFloat badgeCentreY = height * 0.5;
    // Apple circular-arrow style: arrow ring with the accumulated
    // seconds number inside it (5, then 10, 15, ... on repeats).
    self.seekIconView.image =
        YTKACESeekBadgeImage(direction, self.seekAccumulatedSeconds);
    CGFloat iconSize = 42.0;
    self.seekIconView.frame = CGRectMake(
        badgeCentreX - iconSize * 0.5, badgeCentreY - iconSize * 0.5,
        iconSize, iconSize);
    // Badge-sized dark disc behind the ring only (shrunk now that
    // there is no "seconds" caption under it).
    CGFloat shadeSize = 56.0;
    self.seekShadeView.frame = CGRectMake(
        badgeCentreX - shadeSize * 0.5,
        badgeCentreY - shadeSize * 0.5,
        shadeSize, shadeSize);
    self.seekShadeView.layer.cornerRadius = shadeSize * 0.5;

    CGFloat rippleStart = 24.0;
    self.seekRippleView.frame = CGRectMake(
        point.x - rippleStart * 0.5, point.y - rippleStart * 0.5,
        rippleStart, rippleStart);
    self.seekRippleView.layer.cornerRadius = rippleStart * 0.5;
    self.seekRippleView.alpha = 1.0;
    self.seekRippleView.transform = CGAffineTransformIdentity;
    [self.seekOverlayView.layer removeAllAnimations];
    [self.seekRippleView.layer removeAllAnimations];
    [self.seekShadeView.layer removeAllAnimations];
    [self.seekIconView.layer removeAllAnimations];
    self.seekOverlayView.alpha = 1.0;

    CGFloat rippleScale = MAX(width, height) * 1.6 / rippleStart;
    [UIView animateWithDuration:0.55 delay:0.0
        options:UIViewAnimationOptionCurveEaseOut |
            UIViewAnimationOptionAllowUserInteraction
        animations:^{
            self.seekRippleView.transform =
                CGAffineTransformMakeScale(rippleScale, rippleScale);
            self.seekRippleView.alpha = 0.0;
        } completion:nil];
    // Symbol nudges in the seek direction and settles, YouTube-like.
    self.seekIconView.transform =
        CGAffineTransformMakeTranslation(-direction * 10.0, 0.0);
    self.seekShadeView.transform = self.seekIconView.transform;
    self.seekIconView.alpha = 0.0;
    self.seekShadeView.alpha = 0.0;
    [UIView animateWithDuration:0.32 delay:0.0
        usingSpringWithDamping:0.78 initialSpringVelocity:0.4
        options:UIViewAnimationOptionAllowUserInteraction |
            UIViewAnimationOptionBeginFromCurrentState
        animations:^{
            self.seekIconView.transform = CGAffineTransformIdentity;
            self.seekShadeView.transform = CGAffineTransformIdentity;
            self.seekIconView.alpha = 1.0;
            self.seekShadeView.alpha = 1.0;
        } completion:nil];

    // Fade out and reset the accumulator unless another double-tap
    // lands first (generation check).
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW,
                      (int64_t)(0.75 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            if (generation != self.seekFeedbackGeneration) return;
            self.seekAccumulatedSeconds = 0;
            self.seekDirection = 0.0;
            [UIView animateWithDuration:0.28 delay:0.0
                options:UIViewAnimationOptionCurveEaseOut |
                    UIViewAnimationOptionAllowUserInteraction
                animations:^{
                    self.seekOverlayView.alpha = 0.0;
                } completion:nil];
        });
}

- (void)playerPanned:(UIPanGestureRecognizer *)pan {
    if (self.dismissingPlayer) return;
    CGPoint translation = [pan translationInView:self.view];
    CGPoint velocity = [pan velocityInView:self.view];
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self.view.layer removeAllAnimations];
        self.dismissOffset = 0.0;
        self.dismissDragLocked = NO;
        self.dismissDragRejected = NO;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        // Dead zone + direction lock (was: any downward drift moved the
        // morph, and a small flick minimised - too sensitive). The drag
        // must travel 28pt, clearly more down than sideways, before the
        // morph starts tracking; a sideways-first drag is rejected for
        // the whole gesture.
        if (!self.dismissDragLocked && !self.dismissDragRejected) {
            if (fabs(translation.x) > 20.0 &&
                fabs(translation.x) > fabs(translation.y)) {
                self.dismissDragRejected = YES;
                return;
            }
            if (translation.y < 28.0 ||
                translation.y < fabs(translation.x) * 1.5) {
                return;
            }
            self.dismissDragLocked = YES;
        }
        if (self.dismissDragRejected) return;
        CGFloat offset = MAX(translation.y - 28.0, 0.0);
        self.dismissOffset = offset;
        self.view.transform = CGAffineTransformIdentity;
        [self applyMorphProgress:offset / 340.0];
    } else if (pan.state == UIGestureRecognizerStateEnded ||
               pan.state == UIGestureRecognizerStateCancelled ||
               pan.state == UIGestureRecognizerStateFailed) {
        CGFloat offset = MAX(self.dismissOffset, 0.0);
        CGFloat projected = offset + velocity.y * 0.16;
        // Deliberate swipe only: long drag, or a fast flick after a
        // real drag. Small flicks / short drags snap back.
        BOOL shouldMinimise = pan.state == UIGestureRecognizerStateEnded &&
            self.dismissDragLocked &&
            (offset > 150.0 || (projected > 280.0 && offset > 60.0) ||
             (velocity.y > 1000.0 && offset > 80.0));
        self.dismissDragLocked = NO;
        self.dismissDragRejected = NO;
        if (shouldMinimise) {
            [self minimizeWithVelocity:velocity.y];
        } else {
            self.view.transform = CGAffineTransformIdentity;
            [self resetDismissTransformAnimated:YES velocity:velocity.y];
        }
    }
}

- (void)minimizeWithVelocity:(CGFloat)velocity {
    if (self.dismissingPlayer) return;
    self.dismissingPlayer = YES;
    self.view.transform = CGAffineTransformIdentity;
    // Reveal the real mini bar NOW, underneath the morph, before it
    // lands. Previously it was only unhidden in the dismissal
    // completion, leaving a ~0.5s gap/flash after the morph card
    // vanished. The notification unhides the global bar (kept below
    // this view); the handler refreshes whichever bar opened us
    // (global or Downloads). Chevron and swipe both come through here.
    [NSNotificationCenter.defaultCenter
        postNotificationName:YTKACELibraryFullPlayerWillHideNotification
                      object:self];
    dispatch_block_t handler = self.minimizeHandler;
    self.minimizeHandler = nil;
    if (handler != nil) handler();
    [self.presentingViewController.view layoutIfNeeded];
    [self.view.window bringSubviewToFront:self.view];
    CGFloat remaining = MAX(1.0 - self.morphProgressValue, 0.05);
    // Settle ~35% slower than before (was 0.26-0.48s, 0.42s default):
    // Joshua found the morph into the mini bar a bit too fast. Finger
    // tracking above stays 1:1; only this release/settle (and the
    // matching expand/snap-back) is slowed, velocity still counts but
    // is capped lower so a flick can't rush it.
    NSTimeInterval duration = velocity > 100.0
        ? MIN(MAX(remaining * 430.0 / velocity, 0.36), 0.65) : 0.57;
    CGFloat springVelocity = MIN(MAX(velocity / 1200.0 / remaining, 0.0), 2.0);
    [UIView animateWithDuration:duration delay:0.0
        usingSpringWithDamping:0.92 initialSpringVelocity:springVelocity
        options:UIViewAnimationOptionBeginFromCurrentState |
            UIViewAnimationOptionAllowUserInteraction
        animations:^{ [self applyMorphProgress:1.0]; }
        completion:^(__unused BOOL finished) {
            // Morph card now sits exactly on the already-visible real
            // mini bar. Crossfade the player out over it with overlap,
            // then dismiss: there is never a frame with neither bar.
            [self.view.window bringSubviewToFront:self.view];
            [UIView animateWithDuration:0.22 delay:0.0
                options:UIViewAnimationOptionCurveEaseOut |
                    UIViewAnimationOptionBeginFromCurrentState
                animations:^{ self.view.alpha = 0.0; }
                completion:^(__unused BOOL faded) {
                    [self dismissViewControllerAnimated:NO completion:^{
                        self.view.alpha = 1.0;
                        [self applyMorphProgress:0.0];
                        self.dismissingPlayer = NO;
                        self.didExpand = NO;
                    }];
                }];
        }];
}

- (void)minimize {
    [self minimizeWithVelocity:0.0];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)section;
    if (tableView == self.lyricsTable) return self.lyricLines.count;
    return self.session.playlist.count;
}

- (void)fillQueueCell:(YTKACEQueueCell *)cell info:(NSDictionary *)info {
    UIImage *thumb = info[@"thumb"];
    cell.thumb.image = thumb ?: [UIImage systemImageNamed:@"music.note"];
    if (info == nil) {
        cell.detail.text = @" ";
        return;
    }
    NSString *time = YTKACEAudioTime([info[@"duration"] doubleValue]);
    NSString *channel = info[@"channel"];
    cell.detail.text = channel.length != 0 ? [NSString stringWithFormat:@"%@  ·  %@", channel, time] : time;
}

- (UILabel *)lyricLabelInCell:(UITableViewCell *)cell {
    UILabel *label = [cell.contentView viewWithTag:7701];
    if (label == nil) {
        // Own label pinned symmetrically (20pt each side, centred
        // vertically in the row) instead of the default textLabel,
        // whose asymmetric insets made the block look off-centre.
        label = [UILabel new];
        label.tag = 7701;
        label.numberOfLines = 0;
        label.textAlignment = NSTextAlignmentCenter;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:20.0],
            [label.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-20.0],
            [label.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [label.topAnchor constraintGreaterThanOrEqualToAnchor:cell.contentView.topAnchor constant:11.0],
            [label.bottomAnchor constraintLessThanOrEqualToAnchor:cell.contentView.bottomAnchor constant:-11.0]
        ]];
    }
    return label;
}

- (void)styleLyricCell:(UITableViewCell *)cell current:(BOOL)current {
    // Same point size for every line: changing size on highlight changed
    // row height mid-scroll and lines overlapped. Weight/colour only.
    UILabel *label = [self lyricLabelInCell:cell];
    label.font = [UIFont systemFontOfSize:19.0
        weight:current ? UIFontWeightBold : UIFontWeightMedium];
    label.textColor = current
        ? UIColor.labelColor : UIColor.secondaryLabelColor;
    label.alpha = current ? 1.0 : 0.75;
}

- (CGFloat)tableView:(UITableView *)tableView
    heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView != self.lyricsTable) return UITableViewAutomaticDimension;
    // Fixed height per line, measured with the bold font so highlighting
    // can never change layout.
    NSString *text = [self displayLyricText:self.lyricLines[(NSUInteger)indexPath.row][@"text"]];
    CGFloat width = MAX(tableView.bounds.size.width - 40.0, 100.0);
    CGRect rect = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin
        attributes:@{NSFontAttributeName:
            [UIFont systemFontOfSize:19.0 weight:UIFontWeightBold]}
        context:nil];
    return ceil(rect.size.height) + 22.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.lyricsTable) {
        UITableViewCell *cell = [tableView
            dequeueReusableCellWithIdentifier:@"YTKACELyricCell"
            forIndexPath:indexPath];
        BOOL current = indexPath.row == self.currentLyricIndex;
        cell.backgroundColor = UIColor.clearColor;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = nil;
        [self lyricLabelInCell:cell].text = [self displayLyricText:
            self.lyricLines[(NSUInteger)indexPath.row][@"text"]];
        cell.clipsToBounds = YES;
        cell.contentView.clipsToBounds = YES;
        [self styleLyricCell:cell current:current];
        return cell;
    }
    YTKACEQueueCell *cell = [tableView dequeueReusableCellWithIdentifier:@"YTKACEAudioQueueCell"
                                                            forIndexPath:indexPath];
    NSURL *URL = self.session.playlist[(NSUInteger)indexPath.row];
    BOOL current = [URL isEqual:self.session.currentURL];
    UIColor *accent = YTKACEProgressScrubberTint();
    cell.URL = URL;
    cell.title.text = YTKACEMusicTitleForURL(URL);
    cell.title.textColor = current ? accent : UIColor.labelColor;
    cell.playing.hidden = !current;
    cell.playing.tintColor = accent;
    cell.thumb.backgroundColor = YTKACEInterfaceBackgroundColor(self.traitCollection);
    NSDictionary *info = [YTKACEQueueInfoCache() objectForKey:URL.path];
    [self fillQueueCell:cell info:info];
    if (info == nil) {
        __weak YTKACEQueueCell *weakCell = cell;
        __weak YTKACEAudioPlayerController *weakSelf = self;
        YTKACELoadQueueInfo(URL, ^(NSDictionary *loaded) {
            if (![weakCell.URL isEqual:URL]) return;
            [weakSelf fillQueueCell:weakCell info:loaded];
        });
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (tableView == self.lyricsTable) {
        double time = [self.lyricLines[(NSUInteger)indexPath.row][@"time"] doubleValue];
        if (time >= 0.0) {
            [self.session.player seekToTime:CMTimeMakeWithSeconds(time, 600)
                toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
        }
        return;
    }
    NSURL *URL = self.session.playlist[(NSUInteger)indexPath.row];
    [self.session loadURL:URL playlist:self.session.playlist index:indexPath.row];
    [self refresh];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)indexPath;
    return tableView != self.lyricsTable;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView
    editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView
    shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    return NO;
}

- (void)tableView:(UITableView *)tableView
    moveRowAtIndexPath:(NSIndexPath *)source
           toIndexPath:(NSIndexPath *)destination {
    (void)tableView;
    NSMutableArray<NSURL *> *queue = [self.session.playlist mutableCopy];
    NSURL *URL = queue[(NSUInteger)source.row];
    [queue removeObjectAtIndex:(NSUInteger)source.row];
    [queue insertObject:URL atIndex:(NSUInteger)destination.row];
    [self.session updatePlaylist:queue];
    [self refresh];
}

@end
