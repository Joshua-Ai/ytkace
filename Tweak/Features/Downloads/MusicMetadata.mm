#import "MusicMetadata.h"
#import "DownloadLog.h"
#import "DownloadPlaylists.h"
#import "DownloadSponsor.h"
#import "MediaArtwork.h"

#import <UIKit/UIKit.h>
#import "../../Runtime/Localization.h"
#import "../../UI/Notice.h"
#import <PhotosUI/PhotosUI.h>
#import <objc/runtime.h>
#import <sys/xattr.h>

static const char *YTKACEMusicAttribute = "com.ytkace.music";

NSNotificationName const YTKACEMusicMetadataDidChangeNotification =
    @"YTKACEMusicMetadataDidChangeNotification";

static NSObject *MusicMetadataBackfillLock(void) {
    static NSObject *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ lock = [NSObject new]; });
    return lock;
}

static NSString *YTKACECleaned(NSString *value) {
    NSString *result = value ?: @"";
    // Drop bracketed decorations: (Official Video), [HD], (Lyrics), ...
    static NSRegularExpression *brackets;
    static NSRegularExpression *fromBrackets;
    static NSRegularExpression *suffixes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        brackets = [NSRegularExpression regularExpressionWithPattern:
            @"\\s*[\\(\\[][^\\(\\)\\[\\]]*\\b(official|video|audio|lyrics?|hd|hq|4k|"
            @"visualizer|mv|music video|remaster(ed)?|explicit|clean)\\b[^\\(\\)\\[\\]]*[\\)\\]]"
            options:NSRegularExpressionCaseInsensitive error:nil];
        // "(From -Thallumaala)", "(From the series Arcane ...)" etc.
        fromBrackets = [NSRegularExpression regularExpressionWithPattern:
            @"\\s*[\\(\\[]\\s*from\\b[^\\(\\)\\[\\]]*[\\)\\]]"
            options:NSRegularExpressionCaseInsensitive error:nil];
        suffixes = [NSRegularExpression regularExpressionWithPattern:
            @"\\s*[-|]\\s*(official\\s+)?(music\\s+)?(video|audio|lyrics?|visualizer)\\s*$"
            options:NSRegularExpressionCaseInsensitive error:nil];
    });
    result = [brackets stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@""];
    result = [fromBrackets stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@""];
    result = [suffixes stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@""];
    result = [result stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@" \t-–—|"]];
    return result.length != 0 ? result : (value ?: @"");
}

static BOOL YTKACEIsDescriptorWord(NSString *word) {
    static NSSet<NSString *> *descriptors;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        descriptors = [NSSet setWithArray:@[
            @"official", @"video", @"audio", @"lyrics", @"lyric", @"hd",
            @"hq", @"4k", @"visualizer", @"mv", @"remaster", @"remastered",
            @"explicit", @"clean", @"full", @"song", @"music", @"records",
            @"recordings", @"entertainment", @"vevo", @"topic", @"live",
            @"version", @"edit", @"mix", @"remix", @"cover", @"karaoke",
            @"instrumental", @"theme", @"soundtrack", @"ost", @"from"]];
    });
    return [descriptors containsObject:word.lowercaseString];
}

// "Artist - Title" left side must look like a name: 1-4 words, none of
// them a descriptor ("Official Video - ...", "Full Song - ...").
static BOOL YTKACELooksLikeArtistName(NSString *left) {
    NSArray<NSString *> *words = [left componentsSeparatedByCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    NSUInteger count = 0;
    for (NSString *word in words) {
        if (word.length == 0) continue;
        count++;
        if (YTKACEIsDescriptorWord(word)) return NO;
    }
    return count >= 1 && count <= 4;
}

NSDictionary<NSString *, NSString *> *YTKACECleanMusicMetadata(
        NSString *rawTitle, NSString *channel) {
    NSString *title = YTKACECleaned(rawTitle);
    NSString *artist = @"";
    // "(feat. X)" / "ft. X" belongs in the artist line, not the title.
    static NSRegularExpression *featRegex;
    static dispatch_once_t featOnce;
    dispatch_once(&featOnce, ^{
        featRegex = [NSRegularExpression regularExpressionWithPattern:
            @"\\s*[\\(\\[]\\s*(?:feat\\.?|ft\\.?|featuring)\\s+([^\\)\\]]+)[\\)\\]]"
            options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSTextCheckingResult *featMatch = [featRegex firstMatchInString:title
        options:0 range:NSMakeRange(0, title.length)];
    NSString *featured = nil;
    if (featMatch != nil && featMatch.numberOfRanges > 1) {
        featured = [[title substringWithRange:[featMatch rangeAtIndex:1]]
            stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet];
        title = YTKACECleaned([featRegex
            stringByReplacingMatchesInString:title options:0
            range:NSMakeRange(0, title.length) withTemplate:@""]);
    }
    NSString *cleanChannel = [channel stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    BOOL topicChannel = [cleanChannel.lowercaseString hasSuffix:@"- topic"];
    if (topicChannel) {
        artist = [[cleanChannel substringToIndex:cleanChannel.length - 7]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
    // "Einaudi- Experience": surname-dash-title, when the channel
    // confirms the surname.
    NSRange dashRange = [title rangeOfString:@"- "];
    if (dashRange.location != NSNotFound && dashRange.location >= 3 &&
        dashRange.location <= 30) {
        NSString *left = [title substringToIndex:dashRange.location];
        // Whole-word match in the channel name ("Einaudi" in "Ludovico
        // Einaudi"), not a substring ("Ann" in "Channel"), and never a
        // descriptor word.
        NSArray<NSString *> *channelWords = [cleanChannel.lowercaseString
            componentsSeparatedByCharactersInSet:
                [NSCharacterSet alphanumericCharacterSet].invertedSet];
        if ([left rangeOfString:@" "].location == NSNotFound &&
            !YTKACEIsDescriptorWord(left) &&
            [channelWords containsObject:left.lowercaseString]) {
            if (artist.length == 0) artist = cleanChannel;
            title = [title substringFromIndex:dashRange.location + 2];
        }
    }
    // "Artist - Title" (also en/em dashes). Only split when the left side
    // looks like a name, not a sentence.
    for (NSString *separator in @[@" - ", @" – ", @" — "]) {
        NSRange range = [title rangeOfString:separator];
        if (range.location == NSNotFound || range.location == 0 ||
            range.location > 60) {
            continue;
        }
        NSString *left = [title substringToIndex:range.location];
        NSString *right = [title substringFromIndex:range.location + range.length];
        if (right.length == 0) continue;
        if (topicChannel && artist.length != 0) {
            // Topic channel already names the artist; only drop a leading
            // "Artist -" that actually matches that artist. Anything else
            // ("Part 1 - ...") is part of the song title.
            NSString *leftNorm = [left stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet].lowercaseString;
            NSString *artistNorm = artist.lowercaseString;
            BOOL matches = [leftNorm isEqualToString:artistNorm] ||
                [[NSString stringWithFormat:@" %@ ", artistNorm]
                    containsString:[NSString stringWithFormat:@" %@ ", leftNorm]] ||
                [[NSString stringWithFormat:@" %@ ", leftNorm]
                    containsString:[NSString stringWithFormat:@" %@ ", artistNorm]];
            if (!matches) continue;
        } else if (artist.length == 0) {
            if (!YTKACELooksLikeArtistName(left)) continue;
            artist = left;
        } else {
            continue;
        }
        title = right;
        break;
    }
    if (artist.length == 0 && cleanChannel.length != 0) artist = cleanChannel;
    if (featured.length != 0 &&
        [artist.lowercaseString rangeOfString:featured.lowercaseString].location == NSNotFound) {
        artist = artist.length != 0
            ? [NSString stringWithFormat:@"%@, %@", artist, featured]
            : featured;
    }
    NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
    if (title.length != 0) metadata[@"title"] = title;
    if (artist.length != 0) metadata[@"artist"] = artist;
    return metadata;
}

NSDictionary<NSString *, NSString *> *YTKACEStoredMusicMetadata(NSURL *fileURL) {
    const char *path = fileURL.fileSystemRepresentation;
    if (path == NULL) return nil;
    ssize_t length = getxattr(path, YTKACEMusicAttribute, NULL, 0, 0, 0);
    if (length <= 0 || length > 64 * 1024) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)length];
    if (getxattr(path, YTKACEMusicAttribute, data.mutableBytes,
                 (size_t)length, 0, 0) != length) {
        return nil;
    }
    id record = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"title", @"artist", @"album", @"cover", @"clean", @"manual"]) {
        id value = record[key];
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            metadata[key] = value;
        }
    }
    return metadata.count != 0 ? metadata : nil;
}

void YTKACEStoreMusicMetadata(NSURL *fileURL,
                              NSDictionary<NSString *, NSString *> *metadata) {
    const char *path = fileURL.fileSystemRepresentation;
    if (path == NULL || metadata.count == 0) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:metadata
                                                   options:0 error:nil];
    if (data.length != 0) setxattr(path, YTKACEMusicAttribute,
                                    data.bytes, data.length, 0, 0);
}

NSDictionary<NSString *, NSString *> *YTKACEDisplayMusicMetadata(NSURL *fileURL) {
    NSDictionary *stored = YTKACEStoredMusicMetadata(fileURL);
    if ([stored[@"manual"] isEqualToString:@"1"]) {
        // Manual edits display verbatim; never re-parse them.
        NSMutableDictionary *manual = [NSMutableDictionary dictionary];
        NSString *manualTitle = stored[@"title"] ?:
            (fileURL.lastPathComponent.stringByDeletingPathExtension ?: @"");
        if (manualTitle.length != 0) manual[@"title"] = manualTitle;
        if (stored[@"artist"] != nil) manual[@"artist"] = stored[@"artist"];
        if (stored[@"album"] != nil) manual[@"album"] = stored[@"album"];
        return manual;
    }
    NSString *rawTitle = stored[@"title"] ?:
        (fileURL.lastPathComponent.stringByDeletingPathExtension ?: @"");
    NSDictionary *parsed = YTKACECleanMusicMetadata(
        rawTitle, YTKACEStoredChannelName(fileURL));
    NSMutableDictionary *display = [NSMutableDictionary dictionary];
    // Clean-parsed title wins when parsing changed it (split "Artist - Title"
    // or stripped decorations); otherwise the stored/manual title stands.
    NSString *title = parsed[@"title"] ?: rawTitle;
    if (title.length != 0) display[@"title"] = title;
    NSString *artist = stored[@"artist"];
    if (parsed[@"artist"] != nil &&
        ![parsed[@"title"] isEqualToString:rawTitle]) {
        // Filename named the real artist; stored artist may just be the
        // uploading channel (e.g. Jhol / desibeats).
        artist = parsed[@"artist"];
    }
    if (artist.length == 0) artist = parsed[@"artist"];
    if (artist.length != 0) display[@"artist"] = artist;
    if (stored[@"album"] != nil) display[@"album"] = stored[@"album"];
    return display;
}

NSString *YTKACEMusicTitleForURL(NSURL *fileURL) {
    return YTKACEDisplayMusicMetadata(fileURL)[@"title"] ?: @"";
}

NSString *YTKACEMusicArtistForURL(NSURL *fileURL) {
    return YTKACEDisplayMusicMetadata(fileURL)[@"artist"];
}

NSString *YTKACEMusicAlbumForURL(NSURL *fileURL) {
    return YTKACEDisplayMusicMetadata(fileURL)[@"album"];
}

static NSData *YTKACESquareJPEG(NSData *data) {
    UIImage *image = data.length != 0 ? [UIImage imageWithData:data] : nil;
    if (image == nil || image.size.width <= 0.0 || image.size.height <= 0.0) {
        return nil;
    }
    if (fabs(image.size.width - image.size.height) < 2.0) {
        return UIImageJPEGRepresentation(image, 0.9);
    }
    CGFloat side = MIN(image.size.width, image.size.height);
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1.0;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
        initWithSize:CGSizeMake(side, side) format:format];
    UIImage *square = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        (void)context;
        CGFloat scale = MAX(side / image.size.width, side / image.size.height);
        CGSize target = CGSizeMake(image.size.width * scale,
                                   image.size.height * scale);
        [image drawInRect:CGRectMake((side - target.width) / 2.0,
                                     (side - target.height) / 2.0,
                                     target.width, target.height)];
    }];
    return UIImageJPEGRepresentation(square, 0.9);
}

NSData *YTKACESquareArtworkData(NSData *data) {
    return YTKACESquareJPEG(data);
}

static void YTKACEFetchImage(NSString *urlString,
                             void (^completion)(NSData *artwork)) {
    NSURL *URL = [NSURL URLWithString:urlString ?: @""];
    if (URL == nil) {
        completion(nil);
        return;
    }
    [[NSURLSession.sharedSession dataTaskWithURL:URL
        completionHandler:^(NSData *data, __unused NSURLResponse *response,
                            __unused NSError *error) {
        completion(YTKACESquareJPEG(data));
    }] resume];
}

// iTunes Search needs no key; its artwork is square album art. Used only
// when YouTube Music has nothing. The artist must verify before any
// cover/album/artist is taken: a same-title song by someone else is the
// wrong album art. Partial title matches need whole words plus a
// verified artist.
static NSString *YTKACENormalizedForMatch(NSString *value) {
    NSString *result = [value isKindOfClass:NSString.class]
        ? value.lowercaseString : @"";
    NSRegularExpression *punct = [NSRegularExpression
        regularExpressionWithPattern:@"[^\\p{L}\\p{M}\\p{N}]+"
        options:0 error:nil];
    result = [punct stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@" "];
    NSRegularExpression *spaces = [NSRegularExpression
        regularExpressionWithPattern:@"\\s+" options:0 error:nil];
    result = [spaces stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@" "];
    return [result stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
}

static BOOL YTKACEWordBoundaryContains(NSString *haystack, NSString *needle) {
    if (haystack.length == 0 || needle.length == 0) return NO;
    return [[NSString stringWithFormat:@" %@ ", haystack]
        containsString:[NSString stringWithFormat:@" %@ ", needle]];
}

static BOOL YTKACEArtistMatches(NSString *candidate, NSString *wanted) {
    NSString *cand = YTKACENormalizedForMatch(candidate);
    if (cand.length == 0 || wanted.length == 0) return NO;
    // Wanted may list several artists ("A, B"); any one verifying is enough.
    for (NSString *part in [wanted componentsSeparatedByString:@","]) {
        NSString *want = YTKACENormalizedForMatch(part);
        if (want.length == 0) continue;
        if ([cand isEqualToString:want] ||
            YTKACEWordBoundaryContains(cand, want) ||
            YTKACEWordBoundaryContains(want, cand)) return YES;
    }
    return NO;
}

static void YTKACEFetchITunesArtworkInternal(NSString *title,
    NSString *searchArtist, NSString *verifyArtist,
    void (^completion)(NSData *artwork, NSDictionary *metadata));

static void YTKACEFetchITunesArtwork(NSString *title, NSString *artist,
    void (^completion)(NSData *artwork, NSDictionary *metadata)) {
    YTKACEFetchITunesArtworkInternal(title, artist, artist, completion);
}

static void YTKACEFetchITunesArtworkInternal(NSString *title,
    NSString *searchArtist, NSString *verifyArtist,
    void (^completion)(NSData *artwork, NSDictionary *metadata)) {
    if (verifyArtist.length == 0) {
        // No artist to verify against: an iTunes cover would be a guess.
        completion(nil, @{});
        return;
    }
    NSString *term = searchArtist.length != 0
        ? [NSString stringWithFormat:@"%@ %@", searchArtist, title] : title;
    NSURLComponents *components = [NSURLComponents
        componentsWithString:@"https://itunes.apple.com/search"];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"term" value:term],
        [NSURLQueryItem queryItemWithName:@"entity" value:@"song"],
        [NSURLQueryItem queryItemWithName:@"limit" value:@"25"]
    ];
    if (components.URL == nil) {
        completion(nil, @{});
        return;
    }
    [[NSURLSession.sharedSession dataTaskWithURL:components.URL
        completionHandler:^(NSData *data, __unused NSURLResponse *response,
                            __unused NSError *error) {
        id json = data.length != 0
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSArray *results = [json isKindOfClass:NSDictionary.class]
            ? json[@"results"] : nil;
        NSString *wantedTitle = YTKACENormalizedForMatch(title);
        NSDictionary *best = nil;
        BOOL bestExact = NO;
        for (id item in results) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSString *track = item[@"trackName"];
            if (![track isKindOfClass:NSString.class]) continue;
            if (!YTKACEArtistMatches(item[@"artistName"], verifyArtist)) continue;
            NSString *trackNorm = YTKACENormalizedForMatch(track);
            if ([trackNorm isEqualToString:wantedTitle]) {
                best = item;
                bestExact = YES;
                break;
            }
            if (best == nil &&
                (YTKACEWordBoundaryContains(trackNorm, wantedTitle) ||
                 YTKACEWordBoundaryContains(wantedTitle, trackNorm))) {
                double ratio = (double)MIN(trackNorm.length, wantedTitle.length) /
                               (double)MAX(trackNorm.length, wantedTitle.length);
                if (ratio >= 0.5) best = item;
            }
        }
        NSString *artworkURL = best[@"artworkUrl100"];
        if (![artworkURL isKindOfClass:NSString.class] ||
            artworkURL.length == 0) {
            // "Artist, Artist2 Title" searches often miss; retry
            // title-only, but still verify against the known artist.
            if (searchArtist.length != 0) {
                YTKACEFetchITunesArtworkInternal(title, @"", verifyArtist,
                                                 completion);
            } else {
                completion(nil, @{});
            }
            return;
        }
        artworkURL = [artworkURL stringByReplacingOccurrencesOfString:@"100x100"
                                                            withString:@"600x600"];
        NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
        metadata[@"cover"] = @"itunes";
        // Title/artist/album only on an exact, artist-verified match:
        // iTunes knows featured artists the channel name misses
        // (FRIENDS -> Marshmello, Anne-Marie).
        if (bestExact) {
            metadata[@"title"] = best[@"trackName"];
            if ([best[@"artistName"] isKindOfClass:NSString.class] &&
                [best[@"artistName"] length] != 0) {
                metadata[@"artist"] = best[@"artistName"];
            }
            if ([best[@"collectionName"] isKindOfClass:NSString.class]) {
                metadata[@"album"] = best[@"collectionName"];
            }
        }
        YTKACEFetchImage(artworkURL, ^(NSData *artwork) {
            completion(artwork, metadata);
        });
    }] resume];
}

void YTKACEFetchMusicArtwork(NSString *videoID, NSString *title,
                             NSString *artist,
                             void (^completion)(NSData *artwork,
                                                NSDictionary *metadata)) {
    void (^fallback)(void) = ^{
        YTKACEFetchITunesArtwork(title, artist, completion);
    };
    if (videoID.length == 0) {
        fallback();
        return;
    }
    // YouTube Music's own player endpoint: for songs its thumbnails are the
    // square album cover, unlike the 16:9 video thumbnail.
    NSURL *URL = [NSURL URLWithString:
        @"https://music.youtube.com/youtubei/v1/player?prettyPrint=false"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:URL];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    NSDictionary *body = @{
        @"context": @{@"client": @{
            @"clientName": @"WEB_REMIX",
            @"clientVersion": @"1.20241202.01.00"
        }},
        @"videoId": videoID
    };
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body
                                                       options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data, __unused NSURLResponse *response,
                            __unused NSError *error) {
        id json = data.length != 0
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *details = [json isKindOfClass:NSDictionary.class]
            ? json[@"videoDetails"] : nil;
        NSArray *thumbnails = [details isKindOfClass:NSDictionary.class]
            ? details[@"thumbnail"][@"thumbnails"] : nil;
        // Prefer the largest square thumbnail; the largest overall is
        // often a 16:9 video thumb even when square art is also present.
        NSDictionary *largest = nil;
        for (id item in thumbnails) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSInteger w = [item[@"width"] integerValue];
            NSInteger h = [item[@"height"] integerValue];
            if (w <= 0 || h <= 0 || fabs((double)w / (double)h - 1.0) > 0.05) {
                continue;
            }
            if (largest == nil || w > [largest[@"width"] integerValue]) {
                largest = item;
            }
        }
        NSString *artworkURL = largest[@"url"];
        // A 16:9 thumbnail means this is a video, not a song with album
        // art; let the fallback try for a real cover instead.
        NSInteger width = [largest[@"width"] integerValue];
        NSInteger height = [largest[@"height"] integerValue];
        if (![artworkURL isKindOfClass:NSString.class] ||
            artworkURL.length == 0 || width <= 0 || height <= 0 ||
            fabs((double)width / (double)height - 1.0) > 0.05) {
            YTKACEDownloadLog(@"music", @"no square YT Music cover video=%@",
                              videoID);
            fallback();
            return;
        }
        YTKACEDownloadLog(@"music", @"YT Music cover %ldx%ld video=%@",
                          (long)width, (long)height, videoID);
        YTKACEFetchImage(artworkURL, ^(NSData *artwork) {
            if (artwork != nil) {
                completion(artwork, @{@"cover": @"ytmusic"});
            } else {
                fallback();
            }
        });
    }] resume];
}


// MARK: - Backfill for downloads made before the music version

static BOOL YTKACEBackfillRunning = NO;

static BOOL YTKACEIsGoodSquareCover(NSData *data) {
    UIImage *image = data.length != 0 ? [UIImage imageWithData:data] : nil;
    if (image == nil) return NO;
    CGFloat w = image.size.width * image.scale;
    CGFloat h = image.size.height * image.scale;
    return w >= 300.0 && h >= 300.0 && fabs(w / h - 1.0) <= 0.05;
}

static void YTKACEBackfillOne(NSURL *fileURL, BOOL *didNetwork) {
    NSDictionary<NSString *, NSString *> *stored =
        YTKACEStoredMusicMetadata(fileURL);
    NSString *coverMark = stored[@"cover"];
    // Manual edits are never overwritten by cleanup.
    if ([stored[@"manual"] isEqualToString:@"1"]) return;
    BOOL coverDone = [coverMark isEqualToString:@"ytmusic"] ||
        [coverMark isEqualToString:@"itunes"] ||
        [coverMark isEqualToString:@"manual"];
    BOOL cleanDone = [stored[@"clean"] isEqualToString:@"v2"];
    // Only a cover actually fetched from YT Music / iTunes counts as done.
    // Older marks ("existing" square thumbnail art, "backfill", "crop")
    // mean the real album art was never fetched: retry those. Even with
    // the cover done, the metadata cleanup pass (featured artists,
    // "(From ...)" titles) still runs once per song.
    if (coverDone && cleanDone) return;
    if ([coverMark hasPrefix:@"none:"] || [coverMark hasPrefix:@"crop:"]) {
        NSTimeInterval tried = [[coverMark componentsSeparatedByString:@":"]
            .lastObject doubleValue];
        if (NSDate.date.timeIntervalSince1970 - tried < 7.0 * 24.0 * 3600.0) {
            return;
        }
    }

    // Clean title/artist from the filename + stored channel ("- Topic"
    // removed). Existing stored values win; only gaps are filled.
    NSDictionary *parsed = YTKACECleanMusicMetadata(
        stored[@"title"] ?:
            fileURL.lastPathComponent.stringByDeletingPathExtension,
        YTKACEStoredChannelName(fileURL));
    NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"title", @"artist", @"album", @"cover"]) {
        if ([stored[key] length] != 0) metadata[key] = stored[key];
    }
    // Cleaned title wins; cleaned artist fills gaps (featured artists
    // from iTunes below replace it on a confident match).
    if ([parsed[@"title"] length] != 0) metadata[@"title"] = parsed[@"title"];
    if ([metadata[@"artist"] length] == 0 && [parsed[@"artist"] length] != 0) {
        metadata[@"artist"] = parsed[@"artist"];
    }
    NSString *artist = metadata[@"artist"];
    if ([artist.lowercaseString hasSuffix:@"- topic"]) {
        metadata[@"artist"] = [[artist substringToIndex:artist.length - 7]
            stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet];
    }

    NSData *existing = YTKACEMediaArtworkData(fileURL);
    // Existing art being square is NOT enough: pre-music downloads carry
    // square-cropped video thumbnails. Always try real YT Music album
    // art by video ID first, iTunes second, crop only as last resort.
    __block NSData *artwork = nil;
    __block NSDictionary *extra = nil;
    __block BOOL abandoned = NO;
    NSObject *fetchLock = [NSObject new];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    *didNetwork = YES;
    if (coverDone) {
        // Cover already real album art: metadata-only iTunes check for
        // featured artists; artwork result is ignored.
        YTKACEFetchITunesArtwork(metadata[@"title"] ?:
                fileURL.lastPathComponent.stringByDeletingPathExtension,
            metadata[@"artist"],
            ^(__unused NSData *ignored, NSDictionary *fetchedExtra) {
                @synchronized (fetchLock) {
                    if (!abandoned) extra = fetchedExtra;
                }
                dispatch_semaphore_signal(done);
            });
    } else YTKACEFetchMusicArtwork(YTKACEStoredVideoID(fileURL),
                            metadata[@"title"] ?:
                                fileURL.lastPathComponent
                                    .stringByDeletingPathExtension,
                            metadata[@"artist"],
        ^(NSData *fetched, NSDictionary *fetchedExtra) {
            @synchronized (fetchLock) {
                if (!abandoned) {
                    artwork = fetched;
                    extra = fetchedExtra;
                }
            }
            dispatch_semaphore_signal(done);
        });
    long waitResult = dispatch_semaphore_wait(done,
        dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC));
    if (waitResult != 0) {
        // Timed out: stamp nothing (no clean/crop/none) so the song is
        // retried next pass, and ignore the late completion when it lands.
        @synchronized (fetchLock) { abandoned = YES; }
        YTKACEDownloadLog(@"music", @"backfill timed out %@",
                          fileURL.lastPathComponent);
        return;
    }

    if ([extra[@"title"] length] != 0) metadata[@"title"] = extra[@"title"];
    if ([extra[@"artist"] length] != 0) metadata[@"artist"] = extra[@"artist"];
    metadata[@"clean"] = @"v2";
    NSString *source = coverDone ? coverMark
        : (extra[@"cover"] ?: @"backfill");
    BOOL fetched = artwork.length != 0;
    if (artwork.length == 0 && !YTKACEIsGoodSquareCover(existing)) {
        // Last resort: square-crop whatever wide art the file already
        // has, or the video thumbnail, so it at least shows square.
        artwork = YTKACESquareArtworkData(existing);
        source = [NSString stringWithFormat:@"crop:%lld",
            (long long)NSDate.date.timeIntervalSince1970];
    }
    if (artwork.length == 0 && !YTKACEIsGoodSquareCover(existing)) {
        NSString *videoID = YTKACEStoredVideoID(fileURL);
        if (videoID.length != 0) {
            NSURL *thumbURL = [NSURL URLWithString:[NSString
                stringWithFormat:
                    @"https://i.ytimg.com/vi/%@/hqdefault.jpg", videoID]];
            NSData *thumb = thumbURL == nil ? nil
                : [NSData dataWithContentsOfURL:thumbURL];
            artwork = YTKACESquareArtworkData(thumb);
            source = [NSString stringWithFormat:@"crop:%lld",
                (long long)NSDate.date.timeIntervalSince1970];
        }
    }
    if (!coverDone && !fetched && artwork.length == 0) {
        metadata[@"cover"] = [NSString stringWithFormat:@"crop:%lld",
            (long long)NSDate.date.timeIntervalSince1970];
    }
    if (extra[@"album"] != nil && metadata[@"album"] == nil) {
        metadata[@"album"] = extra[@"album"];
    }
    if (!coverDone && artwork.length != 0) {
        // Sidecar JPEG: the library, playlist rows, player and lock
        // screen all read it first (MediaArtwork), and writing it never
        // rewrites the audio file itself, so a playing song is safe.
        NSURL *sidecar = [fileURL.URLByDeletingPathExtension
            URLByAppendingPathExtension:@"jpg"];
        if ([artwork writeToURL:sidecar atomically:YES]) {
            metadata[@"cover"] = source;
        }
    }
    if (!coverDone && metadata[@"cover"] == nil) {
        metadata[@"cover"] = [NSString stringWithFormat:@"none:%lld",
            (long long)NSDate.date.timeIntervalSince1970];
    }
    YTKACEStoreMusicMetadata(fileURL, metadata);
    YTKACEInvalidateMediaInfo(fileURL);
    YTKACEDownloadLog(@"music", @"backfill %@ cover=%@",
                      fileURL.lastPathComponent, metadata[@"cover"]);
}

void YTKACEBackfillOldMusicCovers(void) {
    @synchronized (MusicMetadataBackfillLock()) {
        if (YTKACEBackfillRunning) return;
        YTKACEBackfillRunning = YES;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<NSURL *> *files = YTKACEDownloadedMediaFiles(@[@"Audio"]);
        NSUInteger changed = 0;
        for (NSURL *fileURL in files) {
            @autoreleasepool {
                BOOL didNetwork = NO;
                YTKACEBackfillOne(fileURL, &didNetwork);
                if (didNetwork) {
                    changed++;
                    // Throttle: one song at a time with a breather, and
                    // refresh the visible list in batches, not per song.
                    if (changed % 8 == 0) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [NSNotificationCenter.defaultCenter
                                postNotificationName:
                                    @"YTKACEDownloadLibraryChanged"
                                              object:nil];
                        });
                    }
                    [NSThread sleepForTimeInterval:0.35];
                }
            }
        }
        @synchronized (MusicMetadataBackfillLock()) {
            YTKACEBackfillRunning = NO;
        }
        if (changed != 0) {
            YTKACEDownloadLog(@"music", @"backfill done checked=%lu",
                              (unsigned long)changed);
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter
                    postNotificationName:@"YTKACEDownloadLibraryChanged"
                                  object:nil];
            });
        }
    });
}


// MARK: - Edit song info (long-press)

static void YTKACEApplyManualCover(NSURL *fileURL, NSData *artwork,
                                   NSString *source,
                                   dispatch_block_t completion) {
    NSURL *sidecar = [fileURL.URLByDeletingPathExtension
        URLByAppendingPathExtension:@"jpg"];
    if (artwork.length != 0) {
        [artwork writeToURL:sidecar atomically:YES];
    } else {
        [NSFileManager.defaultManager removeItemAtURL:sidecar error:nil];
        [NSFileManager.defaultManager removeItemAtURL:
            [fileURL.URLByDeletingPathExtension
                URLByAppendingPathExtension:@"png"] error:nil];
    }
    NSMutableDictionary *metadata =
        [YTKACEStoredMusicMetadata(fileURL) mutableCopy]
            ?: [NSMutableDictionary dictionary];
    if (metadata[@"title"] == nil) metadata[@"title"] = YTKACEMusicTitleForURL(fileURL);
    if (metadata[@"artist"] == nil && YTKACEMusicArtistForURL(fileURL) != nil) {
        metadata[@"artist"] = YTKACEMusicArtistForURL(fileURL);
    }
    metadata[@"cover"] = source;
    YTKACEStoreMusicMetadata(fileURL, metadata);
    YTKACEInvalidateMediaInfo(fileURL);
    [NSNotificationCenter.defaultCenter
        postNotificationName:YTKACEMusicMetadataDidChangeNotification
                      object:fileURL];
    [NSNotificationCenter.defaultCenter
        postNotificationName:@"YTKACEDownloadLibraryChanged" object:nil];
    if (completion != nil) completion();
}

@interface YTKACECoverPickerDelegate : NSObject <PHPickerViewControllerDelegate>
@property(nonatomic, copy) NSURL *fileURL;
@property(nonatomic, copy) dispatch_block_t completion;
@end

@implementation YTKACECoverPickerDelegate
- (void)picker:(PHPickerViewController *)picker
    didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (provider == nil) return;
    NSURL *fileURL = self.fileURL;
    dispatch_block_t completion = self.completion;
    [provider loadObjectOfClass:UIImage.class
              completionHandler:^(__kindof id<NSItemProviderReading> object,
                                  __unused NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UIImage *image = [object isKindOfClass:UIImage.class] ? object : nil;
            NSData *square = YTKACESquareArtworkData(
                image != nil ? UIImageJPEGRepresentation(image, 0.95) : nil);
            if (square.length != 0) {
                YTKACEApplyManualCover(fileURL, square, @"manual", completion);
                YTKACEShowNotice(YTKACELocalized(@"Cover updated"));
            }
        });
    }];
}
@end

void YTKACEPresentMusicMetadataEditor(UIViewController *presenter,
                                      NSURL *fileURL,
                                      dispatch_block_t completion) {
    if (presenter == nil || fileURL == nil) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:YTKACELocalized(@"Edit song info")
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    NSArray<NSString *> *fields = @[@"title", @"artist", @"album"];
    NSArray<NSString *> *labels = @[YTKACELocalized(@"Title"),
                                    YTKACELocalized(@"Artist"),
                                    YTKACELocalized(@"Album")];
    NSArray<NSString *> *values = @[
        YTKACEMusicTitleForURL(fileURL) ?: @"",
        YTKACEMusicArtistForURL(fileURL) ?: @"",
        YTKACEMusicAlbumForURL(fileURL) ?: @""];
    for (NSUInteger i = 0; i < fields.count; i++) {
        NSString *label = labels[i];
        NSString *value = values[i];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = label;
            field.text = value;
            field.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
    }
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction
        actionWithTitle:YTKACELocalized(@"Save")
        style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) {
            NSMutableDictionary *metadata =
                [YTKACEStoredMusicMetadata(fileURL) mutableCopy]
                    ?: [NSMutableDictionary dictionary];
            for (NSUInteger i = 0; i < fields.count; i++) {
                NSString *value = [weakAlert.textFields[i].text
                    stringByTrimmingCharactersInSet:
                        NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (value.length != 0) metadata[fields[i]] = value;
                else [metadata removeObjectForKey:fields[i]];
            }
            metadata[@"manual"] = @"1";
            metadata[@"clean"] = @"v2";
            YTKACEStoreMusicMetadata(fileURL, metadata);
            YTKACEInvalidateMediaInfo(fileURL);
            [NSNotificationCenter.defaultCenter
                postNotificationName:YTKACEMusicMetadataDidChangeNotification
                              object:fileURL];
            [NSNotificationCenter.defaultCenter
                postNotificationName:@"YTKACEDownloadLibraryChanged" object:nil];
            if (completion != nil) completion();
        }]];
    [alert addAction:[UIAlertAction
        actionWithTitle:YTKACELocalized(@"Change cover…")
        style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) {
            UIAlertController *sheet = [UIAlertController
                alertControllerWithTitle:YTKACELocalized(@"Change cover")
                message:nil preferredStyle:UIAlertControllerStyleActionSheet];
            [sheet addAction:[UIAlertAction
                actionWithTitle:YTKACELocalized(@"YouTube Music cover")
                style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *a) {
                    YTKACEShowNotice(YTKACELocalized(@"Fetching cover…"));
                    YTKACEFetchMusicArtwork(YTKACEStoredVideoID(fileURL),
                        YTKACEMusicTitleForURL(fileURL),
                        YTKACEMusicArtistForURL(fileURL),
                        ^(NSData *artwork, NSDictionary *extra) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (artwork.length != 0) {
                                YTKACEApplyManualCover(fileURL, artwork,
                                    extra[@"cover"] ?: @"manual", completion);
                                YTKACEShowNotice(YTKACELocalized(@"Cover updated"));
                            } else {
                                YTKACEShowNotice(YTKACELocalized(@"No cover found"));
                            }
                        });
                    });
                }]];
            [sheet addAction:[UIAlertAction
                actionWithTitle:YTKACELocalized(@"iTunes cover")
                style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *a) {
                    YTKACEShowNotice(YTKACELocalized(@"Fetching cover…"));
                    YTKACEFetchITunesArtwork(YTKACEMusicTitleForURL(fileURL),
                        YTKACEMusicArtistForURL(fileURL),
                        ^(NSData *artwork, NSDictionary *extra) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (artwork.length != 0) {
                                YTKACEApplyManualCover(fileURL, artwork,
                                    extra[@"cover"] ?: @"manual", completion);
                                YTKACEShowNotice(YTKACELocalized(@"Cover updated"));
                            } else {
                                YTKACEShowNotice(YTKACELocalized(@"No cover found"));
                            }
                        });
                    });
                }]];
            [sheet addAction:[UIAlertAction
                actionWithTitle:YTKACELocalized(@"Choose from Photos")
                style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *a) {
                    PHPickerConfiguration *config =
                        [[PHPickerConfiguration alloc] init];
                    config.selectionLimit = 1;
                    config.filter = PHPickerFilter.imagesFilter;
                    PHPickerViewController *picker =
                        [[PHPickerViewController alloc]
                            initWithConfiguration:config];
                    YTKACECoverPickerDelegate *delegate =
                        [YTKACECoverPickerDelegate new];
                    delegate.fileURL = fileURL;
                    delegate.completion = completion;
                    picker.delegate = delegate;
                    objc_setAssociatedObject(picker, "YTKACECoverDelegate",
                        delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [presenter presentViewController:picker
                                            animated:YES completion:nil];
                }]];
            [sheet addAction:[UIAlertAction
                actionWithTitle:YTKACELocalized(@"Remove cover")
                style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *a) {
                    YTKACEApplyManualCover(fileURL, nil, @"manual", completion);
                }]];
            [sheet addAction:[UIAlertAction
                actionWithTitle:YTKACELocalized(@"Cancel")
                style:UIAlertActionStyleCancel handler:nil]];
            sheet.popoverPresentationController.sourceView = presenter.view;
            sheet.popoverPresentationController.sourceRect =
                CGRectMake(CGRectGetMidX(presenter.view.bounds),
                           CGRectGetMidY(presenter.view.bounds), 1, 1);
            [presenter presentViewController:sheet animated:YES completion:nil];
        }]];
    [alert addAction:[UIAlertAction
        actionWithTitle:YTKACELocalized(@"Cancel")
        style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}
