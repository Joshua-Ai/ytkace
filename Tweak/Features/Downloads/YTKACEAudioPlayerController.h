#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class YTKACEDownloadPlaybackSession;

@interface YTKACEAudioPlayerController : UIViewController
- (instancetype)initWithSession:(YTKACEDownloadPlaybackSession *)session;
@property(nonatomic, copy, nullable) dispatch_block_t minimizeHandler;
// Mini-bar frame in window coordinates: swipe-down morphs into it and
// presentation expands back out of it (Spotify-style).
@property(nonatomic, assign) CGRect miniTargetFrame;
@property(nonatomic, assign) BOOL expandFromMini;
@end

NS_ASSUME_NONNULL_END
