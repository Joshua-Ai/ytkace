#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Saved playlists in the Downloads tab. Items are keys: the video ID of a
// YouTube download, or "file:<path under Downloads>" for files without one.
// A playlist downloaded from YouTube is grouped into one row in "All".
@interface YTKACEDownloadPlaylist : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy, nullable) NSString *youtubeID;
// Source YouTube playlist link/ID for update checks (local playlists too).
@property(nonatomic, copy, nullable) NSString *sourcePlaylistID;
@property(nonatomic, assign) BOOL sourceAudioOnly;
@property(nonatomic, assign) BOOL downloaded;
@property(nonatomic, strong) NSDate *created;
@property(nonatomic, strong) NSMutableArray<NSString *> *items;
// Order before "Arrange A-Z" was applied; nil when not arranged.
@property(nonatomic, strong, nullable) NSMutableArray<NSString *> *originalItems;
@end

@interface YTKACEDownloadPlaylistStore : NSObject

+ (instancetype)sharedStore;

@property(nonatomic, copy, readonly) NSArray<YTKACEDownloadPlaylist *> *playlists;

- (nullable YTKACEDownloadPlaylist *)playlistWithIdentifier:(NSString *)identifier;
- (YTKACEDownloadPlaylist *)createPlaylistWithTitle:(NSString *)title;
// Groups a playlist download. Downloading the same playlist again adds the
// new videos to the existing group.
- (void)recordDownloadOfPlaylist:(NSString *)groupID
                           title:(NSString *)title
                        videoIDs:(NSArray<NSString *> *)videoIDs
                       audioOnly:(BOOL)audioOnly;
// The key an item of a playlist download gets (audio copies are kept apart).
- (NSString *)keyForVideoID:(NSString *)videoID audioOnly:(BOOL)audioOnly;
- (nullable NSURL *)URLForKey:(NSString *)key library:(NSDictionary<NSString *, NSURL *> *)library;
- (void)renamePlaylist:(YTKACEDownloadPlaylist *)playlist title:(NSString *)title;
- (void)setSourcePlaylistID:(nullable NSString *)playlistID audioOnly:(BOOL)audioOnly forPlaylist:(YTKACEDownloadPlaylist *)playlist;
- (void)deletePlaylist:(YTKACEDownloadPlaylist *)playlist;
- (void)addKeys:(NSArray<NSString *> *)keys toPlaylist:(YTKACEDownloadPlaylist *)playlist;
- (void)removeKey:(NSString *)key fromPlaylist:(YTKACEDownloadPlaylist *)playlist;
- (void)setItems:(NSArray<NSString *> *)items forPlaylist:(YTKACEDownloadPlaylist *)playlist;
// "Arrange A-Z": remembers the current order (first time only), then sorts
// items by the title each key resolves to. Restore puts the remembered
// order back, keeping anything added since at the end.
- (void)arrangePlaylistAlphabetically:(YTKACEDownloadPlaylist *)playlist
                               titles:(NSDictionary<NSString *, NSString *> *)titles;
- (void)restoreOriginalOrderOfPlaylist:(YTKACEDownloadPlaylist *)playlist;
- (void)moveItemInPlaylist:(YTKACEDownloadPlaylist *)playlist
                 fromIndex:(NSUInteger)from
                   toIndex:(NSUInteger)to;
// A file without a video ID was renamed or deleted (destination nil).
- (void)fileMovedFrom:(NSURL *)source to:(nullable NSURL *)destination;

- (NSString *)keyForURL:(NSURL *)URL;
// Every downloaded media file, keyed like playlist items.
- (NSDictionary<NSString *, NSURL *> *)libraryFilesByKey;
- (NSArray<NSURL *> *)resolvedURLsForPlaylist:(YTKACEDownloadPlaylist *)playlist
                                      library:(NSDictionary<NSString *, NSURL *> *)library;

@end

FOUNDATION_EXPORT NSURL *YTKACEDownloadsRootDirectory(void);
FOUNDATION_EXPORT NSArray<NSURL *> *YTKACEDownloadedMediaFiles(NSArray<NSString *> *categories);
FOUNDATION_EXPORT void YTKACEDeleteDownloadedFile(NSURL *URL);
FOUNDATION_EXPORT void YTKACEPostDownloadLibraryChanged(void);

// Thumbnail ("thumb", 16:9), "duration", "channel", "resolution" and "audio"
// for a downloaded file, loaded off the main thread and cached.
// YES for audio-only files (songs): anything in Downloads/Audio, an audio
// file extension wherever it lives, or a file whose cached media info has
// no video track. Video downloads return NO. This decides the thin
// Spotify-style mini bar (audio) vs the floating video player (video),
// including when a mixed queue advances between the two.
FOUNDATION_EXPORT BOOL YTKACEIsAudioOnlyURL(NSURL * _Nullable URL);
FOUNDATION_EXPORT NSDictionary * _Nullable YTKACECachedMediaInfo(NSURL *URL);
FOUNDATION_EXPORT void YTKACELoadMediaInfo(NSURL *URL, void (^completion)(NSDictionary *info));
// Drops the cached thumb/metadata for one file (e.g. after its cover
// sidecar was replaced) so the next load re-reads it.
FOUNDATION_EXPORT void YTKACEInvalidateMediaInfo(NSURL *URL);
FOUNDATION_EXPORT NSString *YTKACEMediaDurationText(NSTimeInterval duration);

NS_ASSUME_NONNULL_END
