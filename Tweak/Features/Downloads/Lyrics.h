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

// Parses LRC synced lyrics into @[@{@"time": seconds, @"text": line}, ...]
// sorted by time. Plain lyrics become lines with time = -1.
NSArray<NSDictionary *> *YTKACEParseLyrics(NSDictionary *lyrics);

// Malayalam -> Latin letters (romanisation, not translation). Nil when
// the line has no Malayalam script.
NSString *_Nullable YTKACERomanisedMalayalam(NSString *_Nullable text);

NS_ASSUME_NONNULL_END
