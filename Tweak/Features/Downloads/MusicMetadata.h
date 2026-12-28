#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Music-friendly metadata for audio downloads: clean title/artist/album and
// square album artwork. Stored in an extended attribute on the file itself,
// like the SponsorBlock record, so it survives renames inside the library.

// Parses a video title + channel into @{title, artist}. Strips decorations
// such as "(Official Video)", "[HD]", "Official Audio"; splits
// "Artist - Title"; a "<Artist> - Topic" channel names the artist.
NSDictionary<NSString *, NSString *> *YTKACECleanMusicMetadata(
    NSString *_Nullable rawTitle, NSString *_Nullable channel);

// Stored metadata for a downloaded file, or nil. Keys: title, artist, album.
NSDictionary<NSString *, NSString *> *_Nullable YTKACEStoredMusicMetadata(NSURL *fileURL);
void YTKACEStoreMusicMetadata(NSURL *fileURL,
                              NSDictionary<NSString *, NSString *> *metadata);

// One shared display metadata for every surface (Downloads list, mini bar,
// full player, lock screen): stored/manual values first, gaps filled by
// clean-parsing the filename + stored channel ("- Topic" removed), so old
// downloads show the same title/artist everywhere.
NSDictionary<NSString *, NSString *> *YTKACEDisplayMusicMetadata(NSURL *fileURL);
// Posted (object = file URL) after manual metadata/cover edits.
extern NSNotificationName const YTKACEMusicMetadataDidChangeNotification;
NSString *YTKACEMusicTitleForURL(NSURL *fileURL);
NSString *_Nullable YTKACEMusicArtistForURL(NSURL *fileURL);
NSString *_Nullable YTKACEMusicAlbumForURL(NSURL *fileURL);

// Fetches square album artwork for a song. Tries YouTube Music (InnerTube
// WEB_REMIX player, whose thumbnails are the square album art for songs)
// first, then the keyless iTunes Search API as a fallback (Spotify's API
// needs a developer key, so it is not used). The completion receives JPEG
// data (center-cropped square) and metadata that may add an album name;
// either may be nil/empty when nothing was found. Always called.
void YTKACEFetchMusicArtwork(NSString *_Nullable videoID,
                             NSString *title,
                             NSString *_Nullable artist,
                             void (^completion)(NSData *_Nullable artwork,
                                                NSDictionary *metadata));

// Backfills square covers + clean title/artist/album for audio downloads
// made before the music version, without re-downloading them. Runs once
// at a time on a background queue, one song at a time (throttled), writes
// the cover as a sidecar JPEG the library/player already read, and never
// overwrites an already-good square cover. Safe to call on every open.
void YTKACEBackfillOldMusicCovers(void);

// Center-crops image data to a square JPEG (nil if undecodable).
NSData *_Nullable YTKACESquareArtworkData(NSData *_Nullable data);

// Long-press "Edit song info": correct title/artist/album and pick a
// cover (YouTube Music, iTunes, Photos, or remove). Manual covers are
// marked so the old-song backfill never overwrites them.
void YTKACEPresentMusicMetadataEditor(UIViewController *presenter,
                                      NSURL *fileURL,
                                      dispatch_block_t _Nullable completion);

NS_ASSUME_NONNULL_END
