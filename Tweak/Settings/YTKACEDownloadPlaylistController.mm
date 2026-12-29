#import "../Features/Interface/OpenLink.h"
#import "YTKACEDownloadPlaylistController.h"
#import "../Features/Downloads/DownloadPlaylists.h"
#import "../Features/Downloads/MusicMetadata.h"
#import "../Features/Downloads/DownloadLog.h"
#import "../Features/Downloads/DownloadSponsor.h"
#import "../Runtime/Localization.h"
#import "../Runtime/Preferences.h"
#import "../UI/Notice.h"
#import "../UI/OverlayButtonHost.h"
#import "../YTKACE.h"

void YTKACEPromptForText(UIViewController *presenter, NSString *title, NSString *text,
                         NSString *actionTitle, void (^completion)(NSString *text)) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = text;
        field.placeholder = YTKACELocalized(@"Name");
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:YTKACELocalized(@"Cancel")
                                              style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        NSString *value = [weakAlert.textFields.firstObject.text
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (value.length != 0) completion(value);
    }]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

static NSString *YTKACEFileDetails(NSURL *URL) {
    NSNumber *size = nil;
    NSDate *date = nil;
    [URL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    [URL getResourceValue:&date forKey:NSURLContentModificationDateKey error:nil];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:[NSByteCountFormatter stringFromByteCount:size.longLongValue
                                                    countStyle:NSByteCountFormatterCountStyleFile]];
    if (URL.pathExtension.length != 0) [parts addObject:URL.pathExtension.uppercaseString];
    if (date != nil) {
        NSRelativeDateTimeFormatter *formatter = [NSRelativeDateTimeFormatter new];
        formatter.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleAbbreviated;
        formatter.dateTimeStyle = NSRelativeDateTimeFormatterStyleNamed;
        NSDate *now = NSDate.date;
        [parts addObject:[formatter localizedStringForDate:[date earlierDate:now] relativeToDate:now]];
    }
    return [parts componentsJoinedByString:@" · "];
}

static UIImage *YTKACEPlaylistSymbol(NSString *name, CGFloat size) {
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold];
    return [UIImage systemImageNamed:name withConfiguration:configuration];
}

@interface YTKACEPlaylistItemCell : UITableViewCell
@property(nonatomic, strong) UIImageView *thumb;
@property(nonatomic, strong) UILabel *badge;
@property(nonatomic, strong) UILabel *title;
@property(nonatomic, strong) UILabel *channel;
@property(nonatomic, strong) UILabel *details;
@property(nonatomic, copy) NSURL *URL;
@property(nonatomic, strong) NSLayoutConstraint *thumbWidth;
@property(nonatomic, strong) NSLayoutConstraint *thumbHeight;
@end

@implementation YTKACEPlaylistItemCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self == nil) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.thumb = [UIImageView new];
    self.thumb.contentMode = UIViewContentModeScaleAspectFill;
    self.thumb.clipsToBounds = YES;
    self.thumb.layer.cornerRadius = 8.0;
    self.thumb.layer.cornerCurve = kCACornerCurveContinuous;
    self.badge = [UILabel new];
    self.badge.font = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightSemibold];
    self.badge.textColor = UIColor.whiteColor;
    self.badge.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.75];
    self.badge.textAlignment = NSTextAlignmentCenter;
    self.badge.layer.cornerRadius = 3.0;
    self.badge.layer.masksToBounds = YES;
    self.title = [UILabel new];
    self.title.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    self.title.numberOfLines = 2;
    self.channel = [UILabel new];
    self.channel.font = [UIFont systemFontOfSize:12.0];
    self.channel.textColor = UIColor.secondaryLabelColor;
    self.details = [UILabel new];
    self.details.font = [UIFont systemFontOfSize:12.0];
    self.details.textColor = UIColor.secondaryLabelColor;
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.title, self.channel, self.details
    ]];
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 2.0;
    for (UIView *view in @[self.thumb, labels]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:view];
    }
    self.badge.translatesAutoresizingMaskIntoConstraints = NO;
    [self.thumb addSubview:self.badge];
    self.thumbWidth = [self.thumb.widthAnchor constraintEqualToConstant:128.0];
    self.thumbHeight = [self.thumb.heightAnchor constraintEqualToConstant:72.0];
    [NSLayoutConstraint activateConstraints:@[
        [self.thumb.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14.0],
        [self.thumb.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        self.thumbWidth,
        self.thumbHeight,
        [self.badge.trailingAnchor constraintEqualToAnchor:self.thumb.trailingAnchor constant:-4.0],
        [self.badge.bottomAnchor constraintEqualToAnchor:self.thumb.bottomAnchor constant:-4.0],
        [self.badge.heightAnchor constraintEqualToConstant:16.0],
        [labels.leadingAnchor constraintEqualToAnchor:self.thumb.trailingAnchor constant:12.0],
        [labels.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-6.0],
        [labels.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor]
    ]];
    return self;
}

- (void)applyURL:(NSURL *)URL surface:(UIColor *)surface {
    self.URL = URL;
    BOOL audio = [URL.path containsString:@"/Downloads/Audio/"];
    // Songs get a small square cover (56x56, no bigger than the old
    // thumbnail height), videos keep the wide thumb.
    self.thumbWidth.constant = audio ? 56.0 : 128.0;
    self.thumbHeight.constant = audio ? 56.0 : 72.0;
    if (audio) {
        self.title.text = YTKACEMusicTitleForURL(URL);
        NSString *artist = YTKACEMusicArtistForURL(URL);
        self.channel.text = artist;
        self.channel.hidden = artist.length == 0;
    } else {
        self.title.text = URL.lastPathComponent.stringByDeletingPathExtension;
    }
    self.title.textColor = UIColor.labelColor;
    self.details.text = YTKACEFileDetails(URL);
    self.thumb.backgroundColor = surface;
    NSDictionary *info = YTKACECachedMediaInfo(URL);
    [self fillInfo:info];
    if (info == nil) {
        __weak YTKACEPlaylistItemCell *weakSelf = self;
        YTKACELoadMediaInfo(URL, ^(NSDictionary *loaded) {
            if ([weakSelf.URL isEqual:URL]) [weakSelf fillInfo:loaded];
        });
    }
}

- (void)fillInfo:(NSDictionary *)info {
    self.thumb.image = info[@"thumb"];
    NSString *channel = info[@"channel"];
    if ([info[@"audio"] boolValue]) {
        self.thumbWidth.constant = 56.0;
        self.thumbHeight.constant = 56.0;
        // Display metadata already handles cleaning and manual edits;
        // re-parsing the raw title here would undo both.
        NSDictionary *display = YTKACEDisplayMusicMetadata(self.URL);
        self.title.text = display[@"title"] ?:
            self.URL.lastPathComponent.stringByDeletingPathExtension;
        channel = display[@"artist"] ?: info[@"artist"] ?: channel;
    }
    self.channel.text = channel;
    self.channel.hidden = channel.length == 0;
    NSTimeInterval duration = [info[@"duration"] doubleValue];
    self.badge.hidden = duration <= 0.0;
    NSString *time = [NSString stringWithFormat:@" %@ ", YTKACEMediaDurationText(duration)];
    if ([info[@"audio"] boolValue]) {
        NSTextAttachment *note = [NSTextAttachment new];
        note.image = [YTKACEPlaylistSymbol(@"music.note", 8.0)
            imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        NSMutableAttributedString *text = [NSMutableAttributedString new];
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]];
        [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:note]];
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:time]];
        self.badge.attributedText = text;
    } else {
        self.badge.text = time;
    }
}

@end

@interface YTKACEPlaylistAddController : UITableViewController
@property(nonatomic, copy) NSArray<NSURL *> *files;
@property(nonatomic, strong) NSMutableSet<NSURL *> *chosen;
@property(nonatomic, copy) void (^doneHandler)(NSArray<NSURL *> *chosen);
@end

@implementation YTKACEPlaylistAddController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = YTKACELocalized(@"Add videos");
    self.chosen = [NSMutableSet set];
    self.tableView.rowHeight = 88.0;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = YTKACEInterfaceBackgroundColor(self.traitCollection);
    [self.tableView registerClass:YTKACEPlaylistItemCell.class forCellReuseIdentifier:@"Item"];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:YTKACELocalized(@"Add") style:UIBarButtonItemStyleDone
               target:self action:@selector(done)];
    [self refreshDoneButton];
    if (self.files.count == 0) {
        UILabel *empty = [UILabel new];
        empty.text = YTKACELocalized(@"No Downloads");
        empty.textColor = UIColor.secondaryLabelColor;
        empty.textAlignment = NSTextAlignmentCenter;
        self.tableView.backgroundView = empty;
    }
}

- (void)refreshDoneButton {
    self.navigationItem.rightBarButtonItem.enabled = self.chosen.count != 0;
    self.navigationItem.rightBarButtonItem.title = self.chosen.count == 0
        ? YTKACELocalized(@"Add")
        : [NSString stringWithFormat:@"%@ (%lu)", YTKACELocalized(@"Add"),
              (unsigned long)self.chosen.count];
}

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)done {
    NSMutableArray<NSURL *> *ordered = [NSMutableArray array];
    for (NSURL *URL in self.files) {
        if ([self.chosen containsObject:URL]) [ordered addObject:URL];
    }
    void (^handler)(NSArray<NSURL *> *) = self.doneHandler;
    [self dismissViewControllerAnimated:YES completion:^{
        if (handler != nil) handler(ordered);
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)self.files.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YTKACEPlaylistItemCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Item"
                                                                   forIndexPath:indexPath];
    NSURL *URL = self.files[(NSUInteger)indexPath.row];
    [cell applyURL:URL surface:YTKACEInterfaceSurfaceColor(self.traitCollection)];
    cell.accessoryType = [self.chosen containsObject:URL]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = YTKACEProgressScrubberTint();
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSURL *URL = self.files[(NSUInteger)indexPath.row];
    if ([self.chosen containsObject:URL]) {
        [self.chosen removeObject:URL];
    } else {
        [self.chosen addObject:URL];
    }
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    [self refreshDoneButton];
}

@end

@interface YTKACEDownloadPlaylistController () <UITableViewDataSource, UITableViewDelegate,
                                                 UIGestureRecognizerDelegate>
@property(nonatomic, strong) YTKACEDownloadPlaylist *playlist;
@property(nonatomic, copy) NSArray<NSString *> *keys;
@property(nonatomic, copy) NSArray<NSURL *> *URLs;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *subtitleLabel;
@property(nonatomic, strong) UIButton *backButton;
@property(nonatomic, strong) UIButton *playButton;
@property(nonatomic, strong) UIButton *shuffleButton;
@property(nonatomic, strong) UIButton *arrangeButton;
@property(nonatomic, strong) UIButton *moreButton;
@property(nonatomic, strong) UITableView *tableView;
@property(nonatomic, strong) UIView *emptyView;
@property(nonatomic, assign) BOOL didAutoCheck;
@end

@implementation YTKACEDownloadPlaylistController

- (instancetype)initWithPlaylist:(YTKACEDownloadPlaylist *)playlist {
    self = [super initWithNibName:nil bundle:nil];
    if (self != nil) self.playlist = playlist;
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (UIButton *)pillWithTitle:(NSString *)title symbol:(NSString *)symbol action:(SEL)action {
    UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
    configuration.title = title;
    configuration.image = YTKACEPlaylistSymbol(symbol, 13.0);
    configuration.imagePadding = 6.0;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(8.0, 14.0, 8.0, 14.0);
    configuration.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
        NSMutableDictionary *updated = [attributes mutableCopy];
        updated[NSFontAttributeName] = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        return updated;
    };
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    button.titleLabel.numberOfLines = 1;
    button.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [button setContentCompressionResistancePriority:UILayoutPriorityRequired
                                            forAxis:UILayoutConstraintAxisHorizontal];
    [button.heightAnchor constraintEqualToConstant:36.0].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.accessibilityIdentifier = @"YTKACEDownloadPlaylist";

    self.backButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.backButton setImage:YTKACEPlaylistSymbol(@"chevron.left", 17.0) forState:UIControlStateNormal];
    self.backButton.accessibilityLabel = YTKACELocalized(@"Back");
    self.backButton.layer.cornerRadius = 18.0;
    [self.backButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    self.titleLabel = [UILabel new];
    self.titleLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightBold];
    self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.subtitleLabel = [UILabel new];
    self.subtitleLabel.font = [UIFont systemFontOfSize:13.0];
    self.subtitleLabel.textColor = UIColor.secondaryLabelColor;
    self.moreButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.moreButton setImage:YTKACEPlaylistSymbol(@"ellipsis", 17.0) forState:UIControlStateNormal];
    self.moreButton.accessibilityLabel = YTKACELocalized(@"More");
    [self.moreButton addTarget:self action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];
    self.playButton = [self pillWithTitle:YTKACELocalized(@"Play all") symbol:@"play.fill"
                                   action:@selector(playAll)];
    self.shuffleButton = [self pillWithTitle:YTKACELocalized(@"Shuffle") symbol:@"shuffle"
                                      action:@selector(shuffleAll)];
    self.arrangeButton = [self pillWithTitle:@"A-Z"
                                      symbol:@"arrow.up.arrow.down"
                                      action:@selector(toggleArrange)];
    self.arrangeButton.accessibilityLabel = YTKACELocalized(@"Arrange A-Z");

    UIStackView *pills = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.playButton, self.shuffleButton, self.arrangeButton, [UIView new]
    ]];
    pills.spacing = 8.0;
    pills.alignment = UIStackViewAlignmentCenter;

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = 88.0;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.allowsSelectionDuringEditing = YES;
    [self.tableView registerClass:YTKACEPlaylistItemCell.class forCellReuseIdentifier:@"Item"];
    [self.tableView setEditing:YES animated:NO];
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(rowPressed:)];
    press.minimumPressDuration = 0.35;
    press.delegate = self;
    [self.tableView addGestureRecognizer:press];

    UILabel *emptyLabel = [UILabel new];
    emptyLabel.text = YTKACELocalized(@"No videos in this playlist");
    emptyLabel.textColor = UIColor.secondaryLabelColor;
    emptyLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    UIButton *addButton = [self pillWithTitle:YTKACELocalized(@"Add videos") symbol:@"plus"
                                       action:@selector(addVideos)];
    UIStackView *empty = [[UIStackView alloc] initWithArrangedSubviews:@[emptyLabel, addButton]];
    empty.axis = UILayoutConstraintAxisVertical;
    empty.alignment = UIStackViewAlignmentCenter;
    empty.spacing = 14.0;
    self.emptyView = empty;

    for (UIView *view in @[self.backButton, self.titleLabel, self.moreButton, self.subtitleLabel,
                           pills, self.tableView, empty]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.backButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8.0],
        [self.backButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8.0],
        [self.backButton.widthAnchor constraintEqualToConstant:36.0],
        [self.backButton.heightAnchor constraintEqualToConstant:36.0],
        [self.titleLabel.centerYAnchor constraintEqualToAnchor:self.backButton.centerYAnchor],
        [self.titleLabel.leadingAnchor constraintEqualToAnchor:self.backButton.trailingAnchor constant:8.0],
        [self.moreButton.centerYAnchor constraintEqualToAnchor:self.backButton.centerYAnchor],
        [self.moreButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.titleLabel.trailingAnchor
                                                                   constant:8.0],
        [self.moreButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8.0],
        [self.moreButton.widthAnchor constraintEqualToConstant:40.0],
        [self.moreButton.heightAnchor constraintEqualToConstant:40.0],
        [self.subtitleLabel.topAnchor constraintEqualToAnchor:self.backButton.bottomAnchor constant:6.0],
        [self.subtitleLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16.0],
        [self.subtitleLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16.0],
        [pills.topAnchor constraintEqualToAnchor:self.subtitleLabel.bottomAnchor constant:10.0],
        [pills.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14.0],
        [pills.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14.0],
        [self.tableView.topAnchor constraintEqualToAnchor:pills.bottomAnchor constant:10.0],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [empty.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [empty.centerYAnchor constraintEqualToAnchor:self.tableView.centerYAnchor constant:-40.0]
    ]];
    [self.titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                     forAxis:UILayoutConstraintAxisHorizontal];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(libraryChanged:)
        name:@"YTKACEDownloadLibraryChanged" object:nil];
    [self applyTheme];
    [self reload];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.didAutoCheck) {
        self.didAutoCheck = YES;
        // Auto playlist: quietly look for new songs in the linked
        // YouTube playlist; only prompts when there are some.
        YTKACECheckPlaylistForNewSongs(self.playlist, self, self.moreButton, NO);
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self applyTheme];
        [self.tableView reloadData];
    }
}

- (void)applyTheme {
    UIColor *background = YTKACEInterfaceBackgroundColor(self.traitCollection);
    self.view.backgroundColor = background;
    self.tableView.backgroundColor = background;
    self.backButton.backgroundColor = UIColor.tertiarySystemFillColor;
    self.backButton.tintColor = UIColor.labelColor;
    self.moreButton.tintColor = UIColor.labelColor;
    self.titleLabel.textColor = UIColor.labelColor;
    UIButtonConfiguration *play = self.playButton.configuration;
    play.baseBackgroundColor = UIColor.labelColor;
    play.baseForegroundColor = background;
    self.playButton.configuration = play;
    UIButtonConfiguration *shuffle = self.shuffleButton.configuration;
    shuffle.baseBackgroundColor = UIColor.tertiarySystemFillColor;
    shuffle.baseForegroundColor = UIColor.labelColor;
    self.shuffleButton.configuration = shuffle;
    UIButtonConfiguration *arrange = self.arrangeButton.configuration;
    arrange.baseBackgroundColor = UIColor.tertiarySystemFillColor;
    arrange.baseForegroundColor = UIColor.labelColor;
    arrange.title = self.playlist.originalItems.count != 0
        ? YTKACELocalized(@"Original") : @"A-Z";
    self.arrangeButton.configuration = arrange;
}

- (void)libraryChanged:(NSNotification *)notification {
    (void)notification;
    dispatch_async(dispatch_get_main_queue(), ^{ [self reload]; });
}

- (void)reload {
    YTKACEDownloadPlaylistStore *store = YTKACEDownloadPlaylistStore.sharedStore;
    if ([store playlistWithIdentifier:self.playlist.identifier] == nil) {
        [self close];
        return;
    }
    NSDictionary<NSString *, NSURL *> *library = [store libraryFilesByKey];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSMutableArray<NSURL *> *URLs = [NSMutableArray array];
    long long bytes = 0;
    for (NSString *key in self.playlist.items) {
        NSURL *URL = [store URLForKey:key library:library];
        if (URL == nil || [URLs containsObject:URL]) continue;
        [keys addObject:key];
        [URLs addObject:URL];
        NSNumber *size = nil;
        [URL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        bytes += size.longLongValue;
    }
    self.keys = keys;
    self.URLs = URLs;
    self.titleLabel.text = self.playlist.title;
    NSUInteger totalCount = self.playlist.downloaded ? self.playlist.items.count : URLs.count;
    NSString *count = [NSString stringWithFormat:YTKACELocalized(@"%lu songs"),
                       (unsigned long)totalCount];
    self.subtitleLabel.text = URLs.count == 0 ? count : [NSString stringWithFormat:@"%@ · %@", count,
        [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]];
    self.emptyView.hidden = URLs.count != 0;
    self.playButton.enabled = URLs.count != 0;
    self.shuffleButton.enabled = URLs.count > 1;
    self.arrangeButton.enabled = URLs.count > 1;
    [self applyTheme];
    [self.tableView reloadData];
}

- (void)close {
    dispatch_block_t handler = self.closeHandler;
    self.closeHandler = nil;
    if (handler != nil) handler();
}

- (void)playAll {
    if (self.URLs.count == 0 || self.playHandler == nil) return;
    self.playHandler(self.URLs, 0, self.playlist.title);
}

- (void)shuffleAll {
    if (self.URLs.count == 0 || self.playHandler == nil) return;
    NSMutableArray<NSURL *> *queue = [self.URLs mutableCopy];
    for (NSInteger index = (NSInteger)queue.count - 1; index > 0; index--) {
        [queue exchangeObjectAtIndex:(NSUInteger)index
                   withObjectAtIndex:(NSUInteger)arc4random_uniform((uint32_t)index + 1)];
    }
    self.playHandler(queue, 0, self.playlist.title);
}

- (void)toggleArrange {
    YTKACEDownloadPlaylistStore *store = YTKACEDownloadPlaylistStore.sharedStore;
    if (self.playlist.originalItems.count != 0) {
        [store restoreOriginalOrderOfPlaylist:self.playlist];
    } else {
        NSMutableDictionary<NSString *, NSString *> *titles =
            [NSMutableDictionary dictionary];
        for (NSUInteger index = 0; index < self.keys.count; index++) {
            titles[self.keys[index]] = YTKACEMusicTitleForURL(self.URLs[index]);
        }
        [store arrangePlaylistAlphabetically:self.playlist titles:titles];
    }
    [self reload];
}

- (void)addVideos {
    YTKACEDownloadPlaylistStore *store = YTKACEDownloadPlaylistStore.sharedStore;
    NSSet<NSString *> *existing = [NSSet setWithArray:self.playlist.items];
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *URL in YTKACEDownloadedMediaFiles(@[@"Video", @"Audio", @"Shorts"])) {
        if (![existing containsObject:[store keyForURL:URL]]) [files addObject:URL];
    }
    [files sortUsingComparator:^NSComparisonResult(NSURL *left, NSURL *right) {
        NSDate *leftDate = nil;
        NSDate *rightDate = nil;
        [left getResourceValue:&leftDate forKey:NSURLContentModificationDateKey error:nil];
        [right getResourceValue:&rightDate forKey:NSURLContentModificationDateKey error:nil];
        return [rightDate ?: NSDate.distantPast compare:leftDate ?: NSDate.distantPast];
    }];
    YTKACEPlaylistAddController *picker =
        [[YTKACEPlaylistAddController alloc] initWithStyle:UITableViewStylePlain];
    picker.files = files;
    YTKACEDownloadPlaylist *playlist = self.playlist;
    picker.doneHandler = ^(NSArray<NSURL *> *chosen) {
        NSMutableArray<NSString *> *keys = [NSMutableArray array];
        for (NSURL *URL in chosen) [keys addObject:[store keyForURL:URL]];
        [store addKeys:keys toPlaylist:playlist];
    };
    UINavigationController *navigation =
        [[UINavigationController alloc] initWithRootViewController:picker];
    navigation.overrideUserInterfaceStyle = self.traitCollection.userInterfaceStyle;
    [self presentViewController:navigation animated:YES completion:nil];
}


// Normalises a title/artist so the same song from different uploads
// ("Song (Official Audio)", "Song ft. X", "Song - Remastered") groups
// together, while live/acoustic/remix versions stay separate.
static NSString *YTKACENormalizedSongKey(NSString *title, NSString *artist) {
    NSString *raw = [NSString stringWithFormat:@"%@ %@",
        title ?: @"", artist ?: @""].lowercaseString;
    NSMutableArray<NSString *> *markers = [NSMutableArray array];
    for (NSString *marker in @[@"live", @"acoustic", @"remix",
                               @"instrumental", @"sped up", @"slowed"]) {
        if ([raw containsString:marker]) [markers addObject:marker];
    }
    NSMutableString *clean = [NSMutableString string];
    NSInteger depth = 0;
    for (NSUInteger i = 0; i < (title ?: @"").length; i++) {
        unichar c = [(title ?: @"") characterAtIndex:i];
        if (c == '(' || c == '[') { depth++; continue; }
        if (c == ')' || c == ']') { if (depth > 0) depth--; continue; }
        if (depth == 0) [clean appendFormat:@"%C", c];
    }
    NSString *text = clean.lowercaseString;
    for (NSString *cut in @[@" feat.", @" feat ", @" ft.", @" ft ",
                            @" featuring ", @" - official", @" official"]) {
        NSRange range = [text rangeOfString:cut];
        if (range.location != NSNotFound) {
            text = [text substringToIndex:range.location];
        }
    }
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    NSSet<NSString *> *drop = [NSSet setWithArray:@[
        @"official", @"audio", @"video", @"lyrics", @"lyric", @"hd",
        @"4k", @"remaster", @"remastered", @"explicit", @"clean",
        @"visualizer", @"mv"]];
    for (NSString *word in [text componentsSeparatedByCharactersInSet:
            [NSCharacterSet alphanumericCharacterSet].invertedSet]) {
        if (word.length != 0 && ![drop containsObject:word]) {
            [words addObject:word];
        }
    }
    NSString *artistKey = (artist ?: @"").lowercaseString;
    for (NSString *cut in @[@" feat.", @" ft.", @" featuring ",
                            @" & ", @" x ", @",", @" - topic"]) {
        NSRange range = [artistKey rangeOfString:cut];
        if (range.location != NSNotFound) {
            artistKey = [artistKey substringToIndex:range.location];
        }
    }
    artistKey = [[artistKey componentsSeparatedByCharactersInSet:
        [NSCharacterSet alphanumericCharacterSet].invertedSet]
        componentsJoinedByString:@" "];
    return [NSString stringWithFormat:@"%@|%@|%@",
        [words componentsJoinedByString:@" "],
        [artistKey stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceCharacterSet],
        [markers componentsJoinedByString:@","]];
}

// Duplicates are judged inside this playlist only: the same song in two
// different playlists is fine and never flagged. Removing extras only
// drops entries from this list; downloads and other playlists are kept.
- (void)findDuplicatesInPlaylist {
    YTKACEDownloadPlaylistStore *store = YTKACEDownloadPlaylistStore.sharedStore;
    NSDictionary<NSString *, NSURL *> *library = [store libraryFilesByKey];
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *groups =
        [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *names =
        [NSMutableDictionary dictionary];
    for (NSString *key in self.playlist.items) {
        NSURL *URL = [store URLForKey:key library:library];
        if (URL == nil) continue;
        NSDictionary *meta = YTKACEDisplayMusicMetadata(URL);
        NSString *videoID = YTKACEStoredVideoID(URL);
        // Smart grouping: normalised title+artist catches the same song
        // from different uploads; video ID is the fallback.
        NSString *groupKey = [(meta[@"title"] ?: @"") length] != 0
            ? YTKACENormalizedSongKey(meta[@"title"], meta[@"artist"])
            : (videoID.length != 0
                ? [@"id:" stringByAppendingString:videoID] : key);
        if (groupKey.length <= 1) continue;
        if (groups[groupKey] == nil) groups[groupKey] = [NSMutableArray array];
        [groups[groupKey] addObject:key];
        names[groupKey] = YTKACEMusicTitleForURL(URL);
    }
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSUInteger extras = 0;
    for (NSString *groupKey in groups) {
        if (groups[groupKey].count > 1) {
            extras += groups[groupKey].count - 1;
            [lines addObject:[NSString stringWithFormat:@"%@ ×%lu",
                names[groupKey], (unsigned long)groups[groupKey].count]];
        }
    }
    if (extras == 0) {
        YTKACEShowNotice(YTKACELocalized(
            @"No duplicates in this playlist"));
        return;
    }
    [lines sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:YTKACELocalized(@"Duplicate songs")
        message:[lines componentsJoinedByString:@"\n"]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak __typeof__(self) weakSelf = self;
    [alert addAction:[UIAlertAction
        actionWithTitle:[NSString stringWithFormat:
            YTKACELocalized(@"Remove %lu extras from this playlist"),
            (unsigned long)extras]
        style:UIAlertActionStyleDestructive
        handler:^(__unused UIAlertAction *action) {
            __typeof__(self) strongSelf = weakSelf;
            if (strongSelf == nil) return;
            NSMutableSet<NSString *> *seen = [NSMutableSet set];
            NSMutableArray<NSString *> *kept = [NSMutableArray array];
            for (NSString *key in strongSelf.playlist.items) {
                NSURL *URL = [store URLForKey:key library:library];
                NSString *groupKey = key;
                if (URL != nil) {
                    NSDictionary *meta = YTKACEDisplayMusicMetadata(URL);
                    NSString *videoID = YTKACEStoredVideoID(URL);
                    groupKey = [(meta[@"title"] ?: @"") length] != 0
                        ? YTKACENormalizedSongKey(meta[@"title"],
                                                  meta[@"artist"])
                        : (videoID.length != 0
                            ? [@"id:" stringByAppendingString:videoID]
                            : key);
                }
                if ([seen containsObject:groupKey]) continue;
                [seen addObject:groupKey];
                [kept addObject:key];
            }
            [store setItems:kept forPlaylist:strongSelf.playlist];
            [strongSelf reload];
            YTKACEShowNotice(YTKACELocalized(
                @"Duplicates removed from this playlist"));
        }]];
    [alert addAction:[UIAlertAction
        actionWithTitle:YTKACELocalized(@"Cancel")
        style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}


- (void)exportPlaylist {
    YTKACEDownloadPlaylistStore *store = YTKACEDownloadPlaylistStore.sharedStore;
    NSDictionary<NSString *, NSURL *> *library = [store libraryFilesByKey];
    NSMutableString *text = [NSMutableString stringWithFormat:
        @"YTKACE Enhanced — %@ (%lu)\n\n", self.playlist.title,
        (unsigned long)self.playlist.items.count];
    NSUInteger number = 1;
    for (NSString *key in self.playlist.items) {
        NSURL *URL = [store URLForKey:key library:library];
        if (URL == nil) continue;
        NSDictionary *meta = YTKACEDisplayMusicMetadata(URL);
        NSMutableString *line = [NSMutableString stringWithFormat:@"%lu. %@",
            (unsigned long)number++,
            meta[@"title"] ?: URL.lastPathComponent];
        if ([meta[@"artist"] length] != 0) {
            [line appendFormat:@" — %@", meta[@"artist"]];
        }
        if ([meta[@"album"] length] != 0) {
            [line appendFormat:@" (%@)", meta[@"album"]];
        }
        NSString *videoID = YTKACEStoredVideoID(URL);
        if (videoID.length != 0) {
            [line appendFormat:@"\nhttps://music.youtube.com/watch?v=%@",
                videoID];
        }
        [text appendFormat:@"%@\n", line];
    }
    NSString *safe = [self.playlist.title
        stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    NSURL *out = [NSURL fileURLWithPath:
        [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"YTKACE-%@.txt",
                safe.length != 0 ? safe : @"Playlist"]]];
    if (![text writeToURL:out atomically:YES
                 encoding:NSUTF8StringEncoding error:nil]) {
        YTKACEShowNotice(YTKACELocalized(@"Export failed"));
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc]
        initWithActivityItems:@[out] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.moreButton;
    share.popoverPresentationController.sourceRect = self.moreButton.bounds;
    [self presentViewController:share animated:YES completion:nil];
}

- (void)showMenu {
    YTKACEDownloadPlaylistStore *store = YTKACEDownloadPlaylistStore.sharedStore;
    YTKACEDownloadPlaylist *playlist = self.playlist;
    __weak YTKACEDownloadPlaylistController *weakSelf = self;
    NSMutableArray<NSDictionary *> *actions = [NSMutableArray array];
    [actions addObject:@{@"title": YTKACELocalized(@"Add videos"),
                         @"icon": YTKACEPlaylistSymbol(@"plus", 17.0),
                         @"handler": ^{ [weakSelf addVideos]; }}];
    [actions addObject:@{@"title": YTKACELocalized(@"Export this playlist"),
                         @"icon": YTKACEPlaylistSymbol(@"square.and.arrow.up", 17.0),
                         @"handler": ^{ [weakSelf exportPlaylist]; }}];
    [actions addObject:@{@"title": YTKACELocalized(@"Find duplicates in this playlist"),
                         @"subtitle": YTKACELocalized(@"Same song in other playlists is fine"),
                         @"icon": YTKACEPlaylistSymbol(@"doc.on.doc", 17.0),
                         @"handler": ^{ [weakSelf findDuplicatesInPlaylist]; }}];
    [actions addObject:@{@"title": YTKACELocalized(@"Rename"),
                         @"icon": YTKACEPlaylistSymbol(@"pencil", 17.0),
                         @"handler": ^{
        YTKACEDownloadPlaylistController *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        YTKACEPromptForText(strongSelf, YTKACELocalized(@"Rename"), playlist.title,
                            YTKACELocalized(@"Save"), ^(NSString *text) {
            [store renamePlaylist:playlist title:text];
        });
    }}];
    NSString *youtubeID = playlist.youtubeID;
    if (youtubeID.length != 0 && ![youtubeID hasPrefix:@"list:"]) {
        [actions addObject:@{@"title": YTKACELocalized(@"Open playlist in YouTube"),
                             @"icon": YTKACEPlaylistSymbol(@"play.rectangle", 17.0),
                             @"handler": ^{
            NSString *link = [NSString stringWithFormat:
                @"https://www.youtube.com/playlist?list=%@", youtubeID];
            YTKACEOpenYouTubeLink([NSURL URLWithString:link], weakSelf.view);
        }}];
    }
    BOOL linked = playlist.sourcePlaylistID.length != 0 ||
        (youtubeID.length != 0 && ![youtubeID hasPrefix:@"list:"]);
    if (linked) {
        [actions addObject:@{@"title": YTKACELocalized(@"Check for new songs"),
                             @"icon": YTKACEPlaylistSymbol(@"arrow.triangle.2.circlepath", 17.0),
                             @"handler": ^{
            YTKACEDownloadPlaylistController *strongSelf = weakSelf;
            if (strongSelf != nil) {
                YTKACECheckPlaylistForNewSongs(playlist, strongSelf,
                                               strongSelf.moreButton, YES);
            }
        }}];
    }
    [actions addObject:@{@"title": YTKACELocalized(linked
                             ? @"Change linked YouTube playlist"
                             : @"Link YouTube playlist"),
                         @"subtitle": YTKACELocalized(@"Paste the playlist link once; new songs are offered automatically"),
                         @"icon": YTKACEPlaylistSymbol(@"link", 17.0),
                         @"handler": ^{
        YTKACEDownloadPlaylistController *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        NSString *current = playlist.sourcePlaylistID.length != 0
            ? [NSString stringWithFormat:
                @"https://www.youtube.com/playlist?list=%@",
                playlist.sourcePlaylistID] : @"";
        YTKACEPromptForText(strongSelf,
            YTKACELocalized(@"Link YouTube playlist"), current,
            YTKACELocalized(@"Link"), ^(NSString *text) {
            NSString *playlistID = YTKACEPlaylistIDFromLink(text);
            if (playlistID.length == 0) {
                YTKACEShowNotice(YTKACELocalized(
                    @"That doesn't look like a playlist link"));
                return;
            }
            BOOL audioOnly = playlist.sourceAudioOnly;
            if (!audioOnly && playlist.items.count != 0) {
                NSUInteger audioCount = 0;
                for (NSString *key in playlist.items) {
                    if ([key hasSuffix:@"#audio"]) audioCount++;
                }
                audioOnly = audioCount * 2 > playlist.items.count;
            }
            // Only save the link once it actually reads as a playlist.
            YTKACEShowNotice(YTKACELocalized(@"Checking playlist…"));
            YTKACEFetchPlaylistLink(playlistID, ^(BOOL success) {
                if (!success) {
                    YTKACEShowNotice(YTKACELocalized(
                        @"Couldn't read that playlist. It may be private."));
                    return;
                }
                [store setSourcePlaylistID:playlistID audioOnly:audioOnly
                               forPlaylist:playlist];
                YTKACECheckPlaylistForNewSongs(playlist, strongSelf,
                                               strongSelf.moreButton, YES);
            });
        });
    }}];
    [actions addObject:@{@"title": YTKACELocalized(@"Delete playlist"),
                         @"subtitle": YTKACELocalized(@"Downloads are kept"),
                         @"icon": YTKACEPlaylistSymbol(@"trash", 17.0),
                         @"handler": ^{
        YTKACEShowYouTubeConfirmation(YTKACELocalized(@"Delete playlist"),
            [NSString stringWithFormat:YTKACELocalized(@"Delete \"%@\"? Downloads are kept."),
                playlist.title],
            YTKACELocalized(@"Delete"), ^{ [store deletePlaylist:playlist]; });
    }}];
    NSArray<NSURL *> *URLs = self.URLs;
    if (URLs.count != 0) {
        [actions addObject:@{@"title": YTKACELocalized(@"Delete playlist and downloads"),
                             @"icon": YTKACEPlaylistSymbol(@"trash.fill", 17.0),
                             @"handler": ^{
            YTKACEShowYouTubeConfirmation(YTKACELocalized(@"Delete playlist and downloads"),
                [NSString stringWithFormat:YTKACELocalized(@"Delete \"%@\" and its %lu downloads?"),
                    playlist.title, (unsigned long)URLs.count],
                YTKACELocalized(@"Delete"), ^{
                    [store deletePlaylist:playlist];
                    for (NSURL *URL in URLs) YTKACEDeleteDownloadedFile(URL);
                });
        }}];
    }
    YTKACEPresentNativeSheet(playlist.title, nil, self.moreButton, actions);
}

// Holding the drag handle reorders; the menu is for the rest of the row.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    CGPoint point = [gestureRecognizer locationInView:self.tableView];
    NSIndexPath *path = [self.tableView indexPathForRowAtPoint:point];
    UITableViewCell *cell = path == nil ? nil : [self.tableView cellForRowAtIndexPath:path];
    if (cell == nil) return NO;
    return CGRectContainsPoint(cell.contentView.bounds,
                               [gestureRecognizer locationInView:cell.contentView]);
}

- (void)rowPressed:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *path = [self.tableView indexPathForRowAtPoint:[press locationInView:self.tableView]];
    if (path == nil || (NSUInteger)path.row >= self.URLs.count) return;
    [[UIImpactFeedbackGenerator.alloc initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    NSURL *URL = self.URLs[(NSUInteger)path.row];
    NSString *key = self.keys[(NSUInteger)path.row];
    YTKACEDownloadPlaylistStore *store = YTKACEDownloadPlaylistStore.sharedStore;
    YTKACEDownloadPlaylist *playlist = self.playlist;
    __weak YTKACEDownloadPlaylistController *weakSelf = self;
    NSInteger row = path.row;
    YTKACEPresentNativeSheet(URL.lastPathComponent.stringByDeletingPathExtension, nil,
        [self.tableView cellForRowAtIndexPath:path] ?: self.tableView, @[
        @{@"title": YTKACELocalized(@"Play"),
          @"icon": YTKACEPlaylistSymbol(@"play", 17.0),
          @"handler": ^{
              YTKACEDownloadPlaylistController *strongSelf = weakSelf;
              if (strongSelf.playHandler != nil && (NSUInteger)row < strongSelf.URLs.count) {
                  strongSelf.playHandler(strongSelf.URLs, row, playlist.title);
              }
          }},
        @{@"title": YTKACELocalized(@"Edit song info"),
          @"icon": YTKACEPlaylistSymbol(@"pencil", 17.0),
          @"handler": ^{
              YTKACEDownloadPlaylistController *strongSelf = weakSelf;
              if (strongSelf != nil) {
                  YTKACEPresentMusicMetadataEditor(strongSelf, URL, ^{
                      [strongSelf reload];
                  });
              }
          }},
        @{@"title": YTKACELocalized(@"Remove from playlist"),
          @"icon": YTKACEPlaylistSymbol(@"minus.circle", 17.0),
          @"handler": ^{ [store removeKey:key fromPlaylist:playlist]; }},
        @{@"title": YTKACELocalized(@"Delete download"),
          @"icon": YTKACEPlaylistSymbol(@"trash", 17.0),
          @"handler": ^{
              YTKACEShowYouTubeConfirmation(YTKACELocalized(@"Delete download"),
                  URL.lastPathComponent.stringByDeletingPathExtension,
                  YTKACELocalized(@"Delete"), ^{ YTKACEDeleteDownloadedFile(URL); });
          }}
    ]);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)self.URLs.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YTKACEPlaylistItemCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Item"
                                                                   forIndexPath:indexPath];
    [cell applyURL:self.URLs[(NSUInteger)indexPath.row]
           surface:YTKACEInterfaceSurfaceColor(self.traitCollection)];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.playHandler != nil) {
        self.playHandler(self.URLs, indexPath.row, self.playlist.title);
    }
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    return YES;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView
           editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    return NO;
}

- (void)tableView:(UITableView *)tableView
    moveRowAtIndexPath:(NSIndexPath *)source
           toIndexPath:(NSIndexPath *)destination {
    (void)tableView;
    NSMutableArray<NSString *> *keys = [self.keys mutableCopy];
    NSMutableArray<NSURL *> *URLs = [self.URLs mutableCopy];
    NSString *key = keys[(NSUInteger)source.row];
    NSURL *URL = URLs[(NSUInteger)source.row];
    [keys removeObjectAtIndex:(NSUInteger)source.row];
    [URLs removeObjectAtIndex:(NSUInteger)source.row];
    [keys insertObject:key atIndex:(NSUInteger)destination.row];
    [URLs insertObject:URL atIndex:(NSUInteger)destination.row];
    self.keys = keys;
    self.URLs = URLs;
    // Videos of a playlist download that aren't saved yet stay at the end.
    NSMutableArray<NSString *> *items = [keys mutableCopy];
    for (NSString *item in self.playlist.items) {
        if (![items containsObject:item]) [items addObject:item];
    }
    [YTKACEDownloadPlaylistStore.sharedStore setItems:items forPlaylist:self.playlist];
}

@end
