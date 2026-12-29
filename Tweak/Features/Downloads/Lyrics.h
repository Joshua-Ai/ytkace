#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Lyrics for downloaded songs, from LRCLIB (free, no API key).
// Result keys: synced (LRC string), plain (string), instrumental (BOOL).
// Completion is called on the main queue, with nil when nothing was found.
// Results (including "not found", for a week) are cached per song on disk.
void YTKACEFetchLyrics(NSString *title,
                       NSString *_Nullable artist,
                       NSString *_Nullable album,
                       NSTimeInterval duration,
                       void (^completion)(NSDictionary *_Nullable lyrics));

// Silently pre-downloads lyrics into the on-disk cache so offline songs
// already have them: every existing audio download, and one song (call
// after a new audio download lands). Sequential, deduplicated per launch,
// safe to call repeatedly; cached songs return instantly.
void YTKACEAutoDownloadLyricsForAllSongs(void);
void YTKACEAutoDownloadLyricsForSong(NSURL *fileURL);

// Parses LRC synced lyrics into @[@{@"time": seconds, @"text": line}, ...]
// sorted by time. Plain lyrics become lines with time = -1.
NSArray<NSDictionary *> *YTKACEParseLyrics(NSDictionary *lyrics);

// Malayalam -> Latin letters (romanisation, not translation). Nil when
// the line has no Malayalam script.
NSString *_Nullable YTKACERomanisedMalayalam(NSString *_Nullable text);

// Any supported script -> Latin letters: Malayalam (custom spelling above),
// plus Devanagari (Hindi), Gurmukhi (Punjabi), Tamil, Telugu, Kannada,
// Bengali, Gujarati, Odia and Arabic/Urdu via on-device transliteration.
// Nil when the line has none of those scripts.
NSString *_Nullable YTKACERomanisedLyrics(NSString *_Nullable text);

NS_ASSUME_NONNULL_END
