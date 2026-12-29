#import "GlobalDownloadMiniPlayer.h"
#import "../../YTKACE.h"
#import "DownloadPlaylists.h"
#import "MediaArtwork.h"
#import "MusicMetadata.h"
#import "YTKACEAudioPlayerController.h"
#import "YTKACEDownloadPlayerController.h"
#import "../../Runtime/Preferences.h"
#import "../SponsorBlock/SponsorPreferences.h"

#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

static NSString * const YTKACEMiniSizeKey = @"YTKACE.Library.MiniPlayerSize";
static NSString * const YTKACEMiniCornerKey = @"YTKACE.Library.MiniPlayerCorner";


@interface YTKACEMiniProgressView : UIView
@property(nonatomic, assign) CGFloat progress;
@property(nonatomic, copy) NSArray<NSDictionary<NSString *, id> *> *segments;
@property(nonatomic, assign) NSTimeInterval duration;
@end

@implementation YTKACEMiniProgressView

- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    [[UIColor colorWithWhite:1.0 alpha:0.3] setFill];
    UIRectFill(self.bounds);
    CGFloat playedWidth = width * MAX(0.0, MIN(1.0, self.progress));
    if (playedWidth > 0.0) {
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGContextSaveGState(context);
        UIRectClip(CGRectMake(0.0, 0.0, playedWidth, height));
        [YTKACEProgressFillImage(width, height) drawInRect:CGRectMake(0.0, 0.0, width, height)];
        CGContextRestoreGState(context);
    }
    if (!isfinite(self.duration) || self.duration <= 0.0 || !YTKACESponsorBlockEnabled()) {
        return;
    }
    for (NSDictionary<NSString *, id> *segment in self.segments) {
        NSString *category = segment[@"category"];
        if (YTKACESponsorCategoryBehavior(category) == 2) continue;
        CGFloat start = (CGFloat)([segment[@"start"] doubleValue] / self.duration) * width;
        CGFloat end = (CGFloat)([segment[@"end"] doubleValue] / self.duration) * width;
        start = MAX(0.0, MIN(width, start));
        end = MAX(start + 1.0, MIN(width, end));
        [YTKACESponsorCategoryColor(category) setFill];
        UIRectFill(CGRectMake(start, 0.0, end - start, height));
    }
}

@end

static UIWindow *YTKACEGlobalWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
        }
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (!window.hidden && window.alpha > 0.0) return window;
        }
    }
    return nil;
}

static UIViewController *YTKACEGlobalPresenter(void) {
    UIViewController *controller = YTKACEGlobalWindow().rootViewController;
    while (controller != nil) {
        if (controller.presentedViewController != nil) {
            controller = controller.presentedViewController;
        } else if ([controller isKindOfClass:UINavigationController.class]) {
            controller = ((UINavigationController *)controller).visibleViewController;
        } else if ([controller isKindOfClass:UITabBarController.class]) {
            controller = ((UITabBarController *)controller).selectedViewController;
        } else {
            break;
        }
    }
    return controller;
}

static BOOL YTKACEIsFullPlayer(UIViewController *controller) {
    return [controller isKindOfClass:YTKACEDownloadPlayerController.class] ||
        [controller isKindOfClass:YTKACEAudioPlayerController.class];
}

static UIView *YTKACEFullPlayerView(void) {
    UIViewController *controller = YTKACEGlobalWindow().rootViewController;
    while (controller != nil) {
        if (YTKACEIsFullPlayer(controller)) return controller.view;
        if (controller.presentedViewController != nil) {
            controller = controller.presentedViewController;
        } else if ([controller isKindOfClass:UINavigationController.class]) {
            UINavigationController *navigation = (UINavigationController *)controller;
            for (UIViewController *child in navigation.viewControllers) {
                if (YTKACEIsFullPlayer(child)) return child.view;
            }
            controller = navigation.visibleViewController;
        } else if ([controller isKindOfClass:UITabBarController.class]) {
            controller = ((UITabBarController *)controller).selectedViewController;
        } else {
            break;
        }
    }
    return nil;
}

static BOOL YTKACEGlobalFullPlayerVisible(void) {
    UIViewController *controller = YTKACEGlobalWindow().rootViewController;
    while (controller != nil) {
        if (YTKACEIsFullPlayer(controller)) return YES;
        if (controller.presentedViewController != nil) {
            controller = controller.presentedViewController;
        } else if ([controller isKindOfClass:UINavigationController.class]) {
            UINavigationController *navigation = (UINavigationController *)controller;
            for (UIViewController *child in navigation.viewControllers) {
                if (YTKACEIsFullPlayer(child)) return YES;
            }
            controller = navigation.visibleViewController;
        } else if ([controller isKindOfClass:UITabBarController.class]) {
            controller = ((UITabBarController *)controller).selectedViewController;
        } else {
            break;
        }
    }
    return NO;
}

static CGFloat YTKACEGlobalTabTop(UIWindow *window) {
    __block CGFloat top = CGRectGetHeight(window.bounds) -
        window.safeAreaInsets.bottom;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];
    while (stack.count != 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (view.hidden || view.alpha < 0.05) continue;
        NSString *name = NSStringFromClass(view.class).lowercaseString;
        BOOL tab = [view isKindOfClass:UITabBar.class] ||
            [name containsString:@"pivotbar"];
        if (tab && CGRectGetHeight(view.bounds) >= 35.0) {
            CGRect frame = [view convertRect:view.bounds toView:window];
            if (CGRectGetMinY(frame) > CGRectGetHeight(window.bounds) * 0.55) {
                top = MIN(top, CGRectGetMinY(frame));
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return top;
}

static UIButton *YTKACEMiniButton(NSString *symbol, CGFloat size, id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:size
                                                        weight:UIImageSymbolWeightBold];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:configuration]
            forState:UIControlStateNormal];
    button.tintColor = UIColor.whiteColor;
    button.layer.shadowColor = UIColor.blackColor.CGColor;
    button.layer.shadowOpacity = 0.45;
    button.layer.shadowRadius = 3.0;
    button.layer.shadowOffset = CGSizeZero;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

// A normal YouTube watch/Shorts page on screen means the downloads mini
// bar should get out of the way (it returns when leaving that page).
static BOOL YTKACEWatchPageVisibleIn(UIViewController *controller, NSInteger depth) {
    if (controller == nil || depth > 8) return NO;
    NSString *name = NSStringFromClass(controller.class);
    BOOL watch = [name containsString:@"YTWatchViewController"] ||
        [name containsString:@"YTWatchLayerViewController"] ||
        [name containsString:@"YTShortsPlayerViewController"] ||
        [name containsString:@"ReelWatchViewController"];
    if (watch && controller.view.window != nil && !controller.view.hidden &&
        controller.view.alpha > 0.05) {
        return YES;
    }
    if (YTKACEWatchPageVisibleIn(controller.presentedViewController, depth + 1)) return YES;
    if ([controller isKindOfClass:UINavigationController.class]) {
        return YTKACEWatchPageVisibleIn(
            ((UINavigationController *)controller).visibleViewController, depth + 1);
    }
    if ([controller isKindOfClass:UITabBarController.class]) {
        return YTKACEWatchPageVisibleIn(
            ((UITabBarController *)controller).selectedViewController, depth + 1);
    }
    for (UIViewController *child in controller.childViewControllers) {
        if (YTKACEWatchPageVisibleIn(child, depth + 1)) return YES;
    }
    return NO;
}

static BOOL YTKACEYouTubeWatchVisible(void) {
    return YTKACEWatchPageVisibleIn(YTKACEGlobalWindow().rootViewController, 0);
}

@interface YTKACEGlobalDownloadMiniPlayer : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, strong) UIView *card;
@property(nonatomic, strong) UIView *content;
@property(nonatomic, strong) UIImageView *artworkView;
@property(nonatomic, strong) CAGradientLayer *shade;
@property(nonatomic, strong) UIButton *playButton;
@property(nonatomic, strong) UIButton *nextButton;
@property(nonatomic, strong) UIButton *previousButton;
@property(nonatomic, strong) UIButton *closeButton;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *artistLabel;
@property(nonatomic, strong) YTKACEMiniProgressView *progressView;
@property(nonatomic, strong) NSTimer *positionTimer;
@property(nonatomic, assign) BOOL interacting;
@property(nonatomic, assign) BOOL dismissing;
@property(nonatomic, assign) BOOL audio;
@property(nonatomic, assign) BOOL videoAttached;
@property(nonatomic, assign) BOOL fullPlayerHiding;
@property(nonatomic, assign) CGFloat baseSize;
@property(nonatomic, assign) CGFloat pinchStartSize;
@property(nonatomic, assign) NSInteger corner;
@property(nonatomic, assign) CGPoint panStartCenter;
@end

@implementation YTKACEGlobalDownloadMiniPlayer

+ (instancetype)sharedPlayer {
    static YTKACEGlobalDownloadMiniPlayer *player;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ player = [YTKACEGlobalDownloadMiniPlayer new]; });
    return player;
}

- (instancetype)init {
    self = [super init];
    if (self == nil) return nil;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    self.baseSize = [defaults doubleForKey:YTKACEMiniSizeKey];
    self.corner = [defaults objectForKey:YTKACEMiniCornerKey] != nil
        ? MAX(0, MIN([defaults integerForKey:YTKACEMiniCornerKey], 3)) : 3;
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(playbackChanged:)
        name:YTKACEDownloadPlaybackDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(playbackChanged:)
        name:YTKACEDownloadPlaybackDidStopNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(playbackChanged:)
        name:YTKACELibraryPiPDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(applicationBecameActive:)
        name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(fullPlayerWillShow:)
        name:YTKACELibraryFullPlayerWillShowNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(fullPlayerWillHide:)
        name:YTKACELibraryFullPlayerWillHideNotification object:nil];
    __weak YTKACEGlobalDownloadMiniPlayer *weakSelf = self;
    [YTKACELibraryPiP sharedPiP].restoreHandler = ^(UIView *owner) {
        YTKACEGlobalDownloadMiniPlayer *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        (void)owner;
        if (YTKACELibraryVideoView().superview == strongSelf.content) {
            dispatch_async(dispatch_get_main_queue(), ^{ [strongSelf refresh]; });
            return;
        }
        [strongSelf openPlayer];
    };
    return self;
}

- (void)buildUI {
    if (self.card != nil) return;
    self.card = [UIView new];
    self.card.layer.shadowColor = UIColor.blackColor.CGColor;
    self.card.layer.shadowOpacity = 0.28;
    self.card.layer.shadowRadius = 16.0;
    self.card.layer.shadowOffset = CGSizeMake(0.0, 6.0);

    self.content = [UIView new];
    self.content.backgroundColor = UIColor.blackColor;
    self.content.layer.cornerRadius = 16.0;
    self.content.layer.cornerCurve = kCACornerCurveContinuous;
    self.content.layer.borderWidth = 0.5;
    self.content.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    self.content.clipsToBounds = YES;
    self.content.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    [self.card addSubview:self.content];


    self.artworkView = [UIImageView new];
    self.artworkView.contentMode = UIViewContentModeScaleAspectFill;
    self.artworkView.clipsToBounds = YES;
    self.artworkView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    [self.content addSubview:self.artworkView];

    self.shade = [CAGradientLayer layer];
    self.shade.colors = @[
        (id)[UIColor colorWithWhite:0.0 alpha:0.45].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.55].CGColor
    ];
    self.shade.locations = @[@0.0, @0.35, @0.6, @1.0];
    [self.content.layer addSublayer:self.shade];

    self.playButton = YTKACEMiniButton(@"pause.fill", 15.0, self, @selector(togglePlayback));
    [self.content addSubview:self.playButton];
    self.closeButton = YTKACEMiniButton(@"xmark", 14.0, self, @selector(closePlayback));
    [self.content addSubview:self.closeButton];
    self.nextButton = YTKACEMiniButton(@"forward.end.fill", 16.0, self,
                                       @selector(playNext));
    [self.content addSubview:self.nextButton];
    self.previousButton = YTKACEMiniButton(@"backward.end.fill", 16.0, self,
                                           @selector(playPrevious));
    [self.content addSubview:self.previousButton];
    self.titleLabel = [UILabel new];
    self.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    self.titleLabel.textColor = UIColor.whiteColor;
    self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.content addSubview:self.titleLabel];
    self.artistLabel = [UILabel new];
    self.artistLabel.font = [UIFont systemFontOfSize:12.0];
    self.artistLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.65];
    self.artistLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.content addSubview:self.artistLabel];

    self.progressView = [YTKACEMiniProgressView new];
    self.progressView.backgroundColor = UIColor.clearColor;
    self.progressView.userInteractionEnabled = NO;
    [self.content addSubview:self.progressView];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(openPlayer)];
    tap.delegate = self;
    [self.card addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handlePan:)];
    pan.delegate = self;
    [self.card addGestureRecognizer:pan];
    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc]
        initWithTarget:self action:@selector(handlePinch:)];
    pinch.delegate = self;
    [self.card addGestureRecognizer:pinch];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    (void)gestureRecognizer;
    return ![touch.view isKindOfClass:UIControl.class];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return [gestureRecognizer isKindOfClass:UIPinchGestureRecognizer.class] ||
        [other isKindOfClass:UIPinchGestureRecognizer.class];
}

- (CGRect)allowedAreaInWindow:(UIWindow *)window {
    UIEdgeInsets safe = window.safeAreaInsets;
    CGFloat margin = 10.0;
    CGFloat top = safe.top + margin;
    CGFloat bottom = MIN(CGRectGetHeight(window.bounds) - safe.bottom,
                         YTKACEGlobalTabTop(window)) - margin;
    CGFloat left = safe.left + margin;
    CGFloat right = CGRectGetWidth(window.bounds) - safe.right - margin;
    return CGRectMake(left, top, MAX(0.0, right - left), MAX(0.0, bottom - top));
}

- (CGFloat)aspectRatio {
    if (self.audio) return 1.0;
    CGSize size = YTKACEDownloadPlaybackSession.sharedSession.player.currentItem.presentationSize;
    CGFloat aspect = size.width > 0.0 && size.height > 0.0
        ? size.width / size.height : 16.0 / 9.0;
    return MAX(9.0 / 16.0, MIN(aspect, 16.0 / 9.0));
}

- (CGFloat)clampedSize:(CGFloat)size inArea:(CGRect)area {
    CGFloat aspect = [self aspectRatio];
    CGFloat maxWidth = CGRectGetWidth(area);
    CGFloat maxHeight = CGRectGetHeight(area) * 0.6;
    CGFloat limit = aspect >= 1.0 ? MIN(maxWidth, maxHeight * aspect)
                                  : MIN(maxHeight, maxWidth / aspect);
    // Floating video stays a tidy card, never huge, even pinched.
    CGFloat cap = UIDevice.currentDevice.userInterfaceIdiom ==
        UIUserInterfaceIdiomPad ? 360.0 : 280.0;
    limit = MIN(limit, aspect >= 1.0 ? cap : cap / aspect);
    CGFloat minimum = MIN(150.0, limit);
    return MAX(minimum, MIN(size, limit));
}

- (CGSize)cardSizeInArea:(CGRect)area {
    // Audio: Spotify-style slim bar spanning the width above the tab bar,
    // not a floating square cover.
    if (self.audio) return CGSizeMake(CGRectGetWidth(area), 58.0);
    CGFloat base = self.baseSize > 0.0 ? self.baseSize :
        (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? 320.0 : 200.0);
    base = [self clampedSize:base inArea:area];
    CGFloat aspect = [self aspectRatio];
    if (aspect >= 1.0) return CGSizeMake(round(base), round(base / aspect));
    return CGSizeMake(round(base * aspect), round(base));
}

- (CGRect)frameForCorner:(NSInteger)corner size:(CGSize)size area:(CGRect)area {
    if (self.audio) {
        return CGRectMake(CGRectGetMinX(area), CGRectGetMaxY(area) - size.height,
                          size.width, size.height);
    }
    CGFloat x = (corner == 0 || corner == 2) ? CGRectGetMinX(area)
                                             : CGRectGetMaxX(area) - size.width;
    CGFloat y = (corner == 0 || corner == 1) ? CGRectGetMinY(area)
                                             : CGRectGetMaxY(area) - size.height;
    return CGRectMake(x, y, size.width, size.height);
}

- (void)applyFrame:(CGRect)frame {
    self.card.bounds = CGRectMake(0.0, 0.0, frame.size.width, frame.size.height);
    self.card.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    self.content.frame = self.card.bounds;
    self.card.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.card.bounds
                                                            cornerRadius:self.audio ? 12.0 : 16.0].CGPath;
    self.content.layer.cornerRadius = self.audio ? 12.0 : 16.0;
    self.content.layer.borderWidth = self.audio ? 0.0 : 0.5;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.shade.frame = self.content.bounds;
    [CATransaction commit];
    CGFloat width = frame.size.width;
    CGFloat height = frame.size.height;
    BOOL audio = self.audio;
    self.artworkView.autoresizingMask = audio ? UIViewAutoresizingNone
        : UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.shade.hidden = audio;
    self.titleLabel.hidden = !audio;
    self.artistLabel.hidden = !audio;
    self.nextButton.hidden = !audio;
    self.previousButton.hidden = !audio;
    self.closeButton.hidden = audio;
    self.content.backgroundColor = audio
        ? [UIColor colorWithWhite:0.13 alpha:0.97] : UIColor.blackColor;
    self.playButton.backgroundColor = audio ? UIColor.clearColor
        : [UIColor colorWithWhite:0.0 alpha:0.45];
    self.playButton.layer.masksToBounds = !audio;
    self.closeButton.backgroundColor = audio ? UIColor.clearColor
        : [UIColor colorWithWhite:0.0 alpha:0.45];
    self.closeButton.layer.masksToBounds = !audio;
    self.progressView.backgroundColor = audio ? UIColor.clearColor
        : [UIColor colorWithWhite:1.0 alpha:0.25];
    self.progressView.layer.cornerRadius = audio ? 0.0 : 1.5;
    self.progressView.layer.masksToBounds = !audio;
    if (audio) {
        CGFloat cover = 44.0;
        self.artworkView.frame = CGRectMake(7.0, (height - cover) / 2.0, cover, cover);
        self.artworkView.layer.cornerRadius = 6.0;
        self.artworkView.layer.masksToBounds = YES;
        CGFloat buttons = 132.0;
        CGFloat labelX = 7.0 + cover + 10.0;
        CGFloat labelWidth = MAX(40.0, width - labelX - buttons);
        BOOL hasArtist = self.artistLabel.text.length != 0;
        self.titleLabel.frame = CGRectMake(labelX, hasArtist ? 9.0 : 18.0,
                                           labelWidth, 20.0);
        self.artistLabel.frame = CGRectMake(labelX, 30.0, labelWidth, 17.0);
        self.previousButton.frame = CGRectMake(width - buttons, (height - 44.0) / 2.0,
                                               44.0, 44.0);
        self.playButton.frame = CGRectMake(width - 88.0, (height - 44.0) / 2.0,
                                           44.0, 44.0);
        self.nextButton.frame = CGRectMake(width - 44.0, (height - 44.0) / 2.0,
                                           44.0, 44.0);
        self.progressView.frame = CGRectMake(8.0, height - 2.0, width - 16.0, 2.0);
    } else {
        self.artworkView.frame = self.content.bounds;
        self.artworkView.layer.cornerRadius = 0.0;
        self.closeButton.frame = CGRectMake(width - 40.0, 8.0, 32.0, 32.0);
        self.closeButton.layer.cornerRadius = 16.0;
        self.playButton.frame = CGRectMake(8.0, height - 52.0, 40.0, 40.0);
        self.playButton.layer.cornerRadius = 20.0;
        self.progressView.frame = CGRectMake(10.0, height - 8.0,
                                             width - 20.0, 3.0);
    }
    [self updateProgress];
}

- (void)updateProgress {
    AVPlayer *player = YTKACEDownloadPlaybackSession.sharedSession.player;
    NSTimeInterval elapsed = CMTimeGetSeconds(player.currentTime);
    NSTimeInterval duration = CMTimeGetSeconds(player.currentItem.duration);
    CGFloat ratio = isfinite(elapsed) && isfinite(duration) && duration > 0.0
        ? (CGFloat)MAX(0.0, MIN(1.0, elapsed / duration)) : 0.0;
    self.progressView.progress = ratio;
    self.progressView.duration = duration;
    self.progressView.segments = YTKACEDownloadPlaybackSession.sharedSession.sponsorSegments;
    [self.progressView setNeedsDisplay];
}

- (BOOL)shouldHideCard {
    if (self.dismissing) return NO;
    return (YTKACEGlobalFullPlayerVisible() && !self.fullPlayerHiding) ||
        [YTKACELibraryPiP sharedPiP].active ||
        (self.audio && YTKACEYouTubeWatchVisible());
}

- (void)layoutCard {
    UIWindow *window = YTKACEGlobalWindow();
    if (window == nil || self.card.superview != window || self.dismissing) return;
    BOOL hidden = [self shouldHideCard];
    if (!YTKACEGlobalFullPlayerVisible()) self.fullPlayerHiding = NO;
    self.card.hidden = hidden;
    [self updateVideoAttachment:!hidden || self.fullPlayerHiding];
    if (hidden || self.interacting) return;
    CGRect area = [self allowedAreaInWindow:window];
    [self applyFrame:[self frameForCorner:self.corner
                                     size:[self cardSizeInArea:area] area:area]];
}

- (void)updateVideoAttachment:(BOOL)visible {
    UIView *video = YTKACELibraryVideoView();
    if (self.audio) {
        if (video.superview == self.content) [video removeFromSuperview];
        self.videoAttached = NO;
        return;
    }
    self.videoAttached = video.superview == self.content;
    if (!visible || self.videoAttached || self.content == nil) return;
    [video removeFromSuperview];
    video.translatesAutoresizingMaskIntoConstraints = YES;
    video.frame = self.content.bounds;
    video.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    ((AVPlayerLayer *)video.layer).videoGravity = AVLayerVideoGravityResizeAspectFill;
    [self.content insertSubview:video atIndex:0];
    self.videoAttached = YES;
    [[YTKACELibraryPiP sharedPiP] useLayer:(AVPlayerLayer *)video.layer owner:video];
}

- (CGRect)targetFrame {
    UIWindow *window = YTKACEGlobalWindow();
    NSURL *URL = YTKACEDownloadPlaybackSession.sharedSession.currentURL;
    if (window == nil || URL == nil) return CGRectNull;
    self.audio = YTKACEIsAudioOnlyURL(URL);
    CGRect area = [self allowedAreaInWindow:window];
    return [self frameForCorner:self.corner size:[self cardSizeInArea:area] area:area];
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    if (self.dismissing) return;
    UIWindow *window = self.card.window;
    if (self.audio) {
        // Spotify-style: swipe the bar left/right to dismiss and stop.
        if (window == nil) return;
        CGPoint translation = [gesture translationInView:window];
        if (gesture.state == UIGestureRecognizerStateBegan) {
            self.interacting = YES;
            self.panStartCenter = self.card.center;
            return;
        }
        if (gesture.state == UIGestureRecognizerStateChanged) {
            self.card.center = CGPointMake(self.panStartCenter.x + translation.x,
                                           self.panStartCenter.y);
            CGFloat fade = 1.0 - MIN(0.6, fabs(translation.x) / 300.0);
            self.card.alpha = fade;
            return;
        }
        if (gesture.state != UIGestureRecognizerStateEnded &&
            gesture.state != UIGestureRecognizerStateCancelled &&
            gesture.state != UIGestureRecognizerStateFailed) {
            return;
        }
        CGPoint velocity = [gesture velocityInView:window];
        if (gesture.state == UIGestureRecognizerStateEnded &&
            (fabs(translation.x) > 80.0 || fabs(velocity.x) > 600.0)) {
            CGFloat direction = (translation.x != 0.0 ? translation.x : velocity.x) < 0.0
                ? -1.0 : 1.0;
            [self dismissTowards:direction velocity:velocity];
            return;
        }
        [UIView animateWithDuration:0.3 delay:0.0 usingSpringWithDamping:0.85
              initialSpringVelocity:0.4 options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.card.center = self.panStartCenter;
            self.card.alpha = 1.0;
        } completion:^(__unused BOOL finished) {
            self.interacting = NO;
            [self layoutCard];
        }];
        return;
    }
    if (window == nil) return;
    CGPoint translation = [gesture translationInView:window];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.interacting = YES;
        self.panStartCenter = self.card.center;
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        self.card.center = CGPointMake(self.panStartCenter.x + translation.x,
                                       self.panStartCenter.y + translation.y);
        return;
    }
    if (gesture.state != UIGestureRecognizerStateEnded &&
        gesture.state != UIGestureRecognizerStateCancelled &&
        gesture.state != UIGestureRecognizerStateFailed) {
        return;
    }
    CGPoint velocity = [gesture velocityInView:window];
    CGRect area = [self allowedAreaInWindow:window];
    CGPoint projected = CGPointMake(self.card.center.x + velocity.x * 0.18,
                                    self.card.center.y + velocity.y * 0.18);
    CGFloat halfWidth = CGRectGetWidth(self.card.bounds) * 0.5;
    BOOL flungLeft = gesture.state == UIGestureRecognizerStateEnded &&
        projected.x + halfWidth * 0.4 < CGRectGetMinX(area) &&
        velocity.x < -500.0;
    BOOL flungRight = gesture.state == UIGestureRecognizerStateEnded &&
        projected.x - halfWidth * 0.4 > CGRectGetMaxX(area) &&
        velocity.x > 500.0;
    if (flungLeft || flungRight) {
        [self dismissTowards:flungLeft ? -1.0 : 1.0 velocity:velocity];
        return;
    }
    BOOL left = projected.x < CGRectGetMidX(area);
    BOOL top = projected.y < CGRectGetMidY(area);
    self.corner = (top ? 0 : 2) + (left ? 0 : 1);
    [NSUserDefaults.standardUserDefaults setInteger:self.corner forKey:YTKACEMiniCornerKey];
    CGRect target = [self frameForCorner:self.corner size:self.card.bounds.size area:area];
    [UIView animateWithDuration:0.45 delay:0.0 usingSpringWithDamping:0.82
          initialSpringVelocity:0.4 options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.card.center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
    } completion:^(__unused BOOL finished) {
        self.interacting = NO;
    }];
}

- (void)handlePinch:(UIPinchGestureRecognizer *)gesture {
    if (self.audio) return;
    UIWindow *window = self.card.window;
    if (window == nil) return;
    CGRect area = [self allowedAreaInWindow:window];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.interacting = YES;
        CGSize size = self.card.bounds.size;
        self.pinchStartSize = MAX(size.width, size.height);
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        self.baseSize = [self clampedSize:self.pinchStartSize * gesture.scale inArea:area];
        [self applyFrame:[self frameForCorner:self.corner
                                         size:[self cardSizeInArea:area] area:area]];
        return;
    }
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled ||
        gesture.state == UIGestureRecognizerStateFailed) {
        [NSUserDefaults.standardUserDefaults setDouble:self.baseSize forKey:YTKACEMiniSizeKey];
        self.interacting = NO;
        [self layoutCard];
    }
}

- (void)dismissTowards:(CGFloat)direction velocity:(CGPoint)velocity {
    if (self.dismissing) return;
    self.dismissing = YES;
    self.interacting = NO;
    // Crash fix, second attempt: v1.31 stopped playback synchronously
    // inside the gesture handler, which synchronously posted DidStop,
    // tore down remote commands / PiP / Now Playing and re-entered UI
    // code while UIKit was still dispatching the pan's Ended state -
    // and it still crashed on device. Now: pause only (no teardown,
    // no notifications), slide the card out, remove it, and only then
    // run the full stop on the next runloop turn, outside both the
    // gesture dispatch and the animation. Gesture recognizers are
    // left alone (toggling enabled mid-dispatch is itself unsafe);
    // interaction is disabled on the card instead.
    self.card.userInteractionEnabled = NO;
    [self.positionTimer invalidate];
    self.positionTimer = nil;
    [YTKACEDownloadPlaybackSession.sharedSession.player pause];
    CGFloat distance = CGRectGetWidth(self.card.window.bounds);
    if (distance <= 0.0) distance = CGRectGetWidth(UIScreen.mainScreen.bounds);
    UIView *card = self.card;
    [UIView animateWithDuration:0.25 delay:0.0
                        options:UIViewAnimationOptionCurveEaseOut |
                            UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        card.center = CGPointMake(card.center.x + direction * distance,
                                  card.center.y + velocity.y * 0.08);
        card.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        [card.layer removeAllAnimations];
        [card removeFromSuperview];
        card.alpha = 1.0;
        card.userInteractionEnabled = YES;
        self.interacting = NO;
        self.dismissing = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self closePlayback];
        });
    }];
}

- (void)fullPlayerWillHide:(NSNotification *)notification {
    (void)notification;
    if (YTKACEDownloadPlaybackSession.sharedSession.currentURL == nil) return;
    self.fullPlayerHiding = YES;
    [self refresh];
}

- (void)fullPlayerWillShow:(NSNotification *)notification {
    (void)notification;
    self.fullPlayerHiding = NO;
    self.card.hidden = YES;
    [self updateVideoAttachment:NO];
}

- (void)playbackChanged:(NSNotification *)notification {
    (void)notification;
    dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
}

- (void)applicationBecameActive:(NSNotification *)notification {
    (void)notification;
    if (self.card == nil) return;
    dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
}

// Keep the real mini bar visible underneath the morphing full player
// while it minimises: never bring it in front of the player mid-morph
// (that pop, plus unhiding only after dismissal, read as a flash).
- (void)placeCardInWindow:(UIWindow *)window {
    if (window == nil || self.card == nil || self.dismissing ||
        YTKACEDownloadPlaybackSession.sharedSession.currentURL == nil) return;
    if (self.card.superview != window) {
        [self.card removeFromSuperview];
        [window addSubview:self.card];
    }
    UIView *playerView = self.fullPlayerHiding ? YTKACEFullPlayerView() : nil;
    // Presented player view sits inside a transition container, not
    // directly in the window: walk up to the ancestor that is a direct
    // window subview and insert below THAT. The old direct-superview
    // check failed, fell through to bringSubviewToFront, and the bar
    // popped in front of the morph (flash).
    UIView *playerAncestor = playerView;
    while (playerAncestor != nil && playerAncestor.superview != window) {
        playerAncestor = playerAncestor.superview;
    }
    if (playerAncestor != nil && playerView.window == window) {
        [window insertSubview:self.card belowSubview:playerAncestor];
    } else {
        [window bringSubviewToFront:self.card];
    }
}

- (void)refresh {
    [self buildUI];
    YTKACEDownloadPlaybackSession *session =
        YTKACEDownloadPlaybackSession.sharedSession;
    NSURL *URL = session.currentURL;
    if (URL == nil) {
        [self.positionTimer invalidate];
        self.positionTimer = nil;
        [self updateVideoAttachment:NO];
        if (!self.dismissing) {
            [self.card.layer removeAllAnimations];
            [self.card removeFromSuperview];
            self.card.alpha = 1.0;
            self.card.userInteractionEnabled = YES;
            self.interacting = NO;
        }
        return;
    }
    UIWindow *window = YTKACEGlobalWindow();
    if (window == nil) return;
    [self placeCardInWindow:window];
    self.audio = YTKACEIsAudioOnlyURL(URL);
    if (!self.audio && YTKACECachedMediaInfo(URL) == nil) {
        // Audio-only file in a video container: re-check once its media
        // info (no video track) has loaded, so it gets the thin bar.
        __weak YTKACEGlobalDownloadMiniPlayer *weakSelf = self;
        YTKACELoadMediaInfo(URL, ^(NSDictionary *info) {
            YTKACEGlobalDownloadMiniPlayer *strongSelf = weakSelf;
            if ([info[@"audio"] boolValue] &&
                [YTKACEDownloadPlaybackSession.sharedSession.currentURL
                    isEqual:URL]) {
                [strongSelf refresh];
            }
        });
    }
    self.artworkView.hidden = !self.audio;
    self.artworkView.image = self.audio ? YTKACEMediaArtworkImage(URL) : nil;
    if (self.audio) {
        // Same shared display metadata as list/full player/lock screen.
        self.titleLabel.text = YTKACEMusicTitleForURL(URL);
        self.artistLabel.text = YTKACEMusicArtistForURL(URL);
    }
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:self.audio ? 22.0 : 15.0
                                                        weight:UIImageSymbolWeightBold];
    NSString *symbol = session.player.rate == 0.0f ? @"play.fill" : @"pause.fill";
    [self.playButton setImage:[UIImage systemImageNamed:symbol withConfiguration:configuration]
                     forState:UIControlStateNormal];
    [self layoutCard];
    if (self.positionTimer == nil) {
        __weak YTKACEGlobalDownloadMiniPlayer *weakSelf = self;
        self.positionTimer = [NSTimer scheduledTimerWithTimeInterval:0.35
            repeats:YES block:^(__unused NSTimer *timer) {
                YTKACEGlobalDownloadMiniPlayer *strongSelf = weakSelf;
                if (strongSelf == nil || strongSelf.dismissing ||
                    YTKACEDownloadPlaybackSession.sharedSession.currentURL == nil) {
                    return;
                }
                [strongSelf layoutCard];
                [strongSelf updateProgress];
                UIWindow *activeWindow = YTKACEGlobalWindow();
                if (strongSelf.card.superview != activeWindow) [strongSelf refresh];
                if (YTKACEDownloadPlaybackSession.sharedSession.currentURL != nil) {
                    [strongSelf placeCardInWindow:activeWindow];
                }
            }];
    }
}

- (void)togglePlayback {
    [YTKACEDownloadPlaybackSession.sharedSession togglePlayback];
}

- (void)playNext {
    [YTKACEDownloadPlaybackSession.sharedSession playNext];
}

- (void)playPrevious {
    [YTKACEDownloadPlaybackSession.sharedSession playPrevious];
}

- (void)closePlayback {
    if (YTKACEDownloadPlaybackSession.sharedSession.currentURL == nil) return;
    // Session stop already stops PiP; calling it here too stopped
    // PiP twice back-to-back (verified duplicate).
    [YTKACEDownloadPlaybackSession.sharedSession stop];
}

- (void)openPlayer {
    if (self.dismissing) return;
    YTKACEDownloadPlaybackSession *session =
        YTKACEDownloadPlaybackSession.sharedSession;
    if (session.currentURL == nil) return;
    UIViewController *presenter = YTKACEGlobalPresenter();
    if (presenter == nil || YTKACEGlobalFullPlayerVisible()) {
        return;
    }
    BOOL audio = YTKACEIsAudioOnlyURL(session.currentURL);
    UIViewController *player = audio
        ? [[YTKACEAudioPlayerController alloc] initWithSession:session]
        : [[YTKACEDownloadPlayerController alloc] initWithSession:session];
    __weak YTKACEGlobalDownloadMiniPlayer *weakSelf = self;
    dispatch_block_t minimized = ^{ [weakSelf refresh]; };
    if (audio) {
        ((YTKACEAudioPlayerController *)player).minimizeHandler = minimized;
    } else {
        ((YTKACEDownloadPlayerController *)player).minimizeHandler = minimized;
    }
    if (!audio && self.card.superview != nil && !self.card.hidden) {
        ((YTKACEDownloadPlayerController *)player).sourceFrame =
            [self.card convertRect:self.card.bounds toView:nil];
    }
    if (audio) {
        // Expand morph out of the mini bar; no modal slide animation.
        YTKACEAudioPlayerController *audioPlayer =
            (YTKACEAudioPlayerController *)player;
        audioPlayer.expandFromMini = YES;
        audioPlayer.miniTargetFrame = self.card.superview != nil &&
                !self.card.hidden
            ? [self.card convertRect:self.card.bounds toView:nil]
            : YTKACEMiniPlayerTargetFrame();
    }
    self.card.hidden = YES;
    [self updateVideoAttachment:NO];
    [presenter presentViewController:player animated:!audio completion:nil];
}

@end

void YTKACEInstallGlobalDownloadMiniPlayer(void) {
    [YTKACEGlobalDownloadMiniPlayer sharedPlayer];
}

CGRect YTKACEMiniPlayerTargetFrame(void) {
    return [[YTKACEGlobalDownloadMiniPlayer sharedPlayer] targetFrame];
}
