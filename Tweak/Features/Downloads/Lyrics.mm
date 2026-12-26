#import "Lyrics.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *YTKACELyricsCacheKey(NSString *title, NSString *artist,
                                      NSTimeInterval duration) {
    NSString *raw = [NSString stringWithFormat:@"%@|%@|%ld",
        title.lowercaseString ?: @"", artist.lowercaseString ?: @"",
        (long)llround(duration)];
    NSData *data = [raw dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static NSURL *YTKACELyricsCacheURL(NSString *key) {
    NSURL *caches = [NSFileManager.defaultManager
        URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [caches URLByAppendingPathComponent:@"YTKACELyrics" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir
        withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:[key stringByAppendingPathExtension:@"json"]];
}

static NSDictionary *YTKACELyricsFromRecord(NSDictionary *record) {
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSString *synced = record[@"syncedLyrics"];
    NSString *plain = record[@"plainLyrics"];
    if ([synced isKindOfClass:NSString.class] && synced.length != 0) result[@"synced"] = synced;
    if ([plain isKindOfClass:NSString.class] && plain.length != 0) result[@"plain"] = plain;
    if ([record[@"instrumental"] boolValue]) result[@"instrumental"] = @YES;
    return result.count != 0 ? result : nil;
}

static void YTKACELyricsRequest(NSURL *URL, void (^completion)(id _Nullable json)) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:URL
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15.0];
    [request setValue:@"YTKACE-Music/1.1 (https://github.com/Joshua-Ai/ytkace)"
        forHTTPHeaderField:@"User-Agent"];
    [[NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            id json = nil;
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            if (error == nil && data.length != 0 && status == 200) {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            }
            completion(json);
        }] resume];
}

static NSURL *YTKACELRCLIBURL(NSString *path, NSDictionary<NSString *, NSString *> *params) {
    NSURLComponents *components = [NSURLComponents
        componentsWithString:[@"https://lrclib.net/api/" stringByAppendingString:path]];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    for (NSString *name in params) {
        if (params[name].length != 0) {
            [items addObject:[NSURLQueryItem queryItemWithName:name value:params[name]]];
        }
    }
    components.queryItems = items;
    return components.URL;
}

void YTKACEFetchLyrics(NSString *title, NSString *artist, NSString *album,
                       NSTimeInterval duration,
                       void (^completion)(NSDictionary *lyrics)) {
    void (^finish)(NSDictionary *) = ^(NSDictionary *lyrics) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(lyrics); });
    };
    if (title.length == 0) { finish(nil); return; }

    NSString *key = YTKACELyricsCacheKey(title, artist, duration);
    NSURL *cacheURL = YTKACELyricsCacheURL(key);
    NSData *cached = [NSData dataWithContentsOfURL:cacheURL];
    if (cached.length != 0) {
        NSDictionary *entry = [NSJSONSerialization JSONObjectWithData:cached options:0 error:nil];
        if ([entry isKindOfClass:NSDictionary.class]) {
            NSDictionary *lyrics = entry[@"lyrics"];
            if ([lyrics isKindOfClass:NSDictionary.class] && lyrics.count != 0) {
                finish(lyrics);
                return;
            }
            NSTimeInterval age = NSDate.date.timeIntervalSince1970 -
                [entry[@"fetchedAt"] doubleValue];
            if (age < 7.0 * 24.0 * 3600.0) { finish(nil); return; }
        }
    }

    void (^storeAndFinish)(NSDictionary *) = ^(NSDictionary *lyrics) {
        NSDictionary *entry = @{
            @"fetchedAt": @(NSDate.date.timeIntervalSince1970),
            @"lyrics": lyrics ?: @{},
        };
        NSData *data = [NSJSONSerialization dataWithJSONObject:entry options:0 error:nil];
        [data writeToURL:cacheURL atomically:YES];
        finish(lyrics);
    };

    void (^search)(void) = ^{
        NSURL *URL = YTKACELRCLIBURL(@"search", @{
            @"track_name": title ?: @"",
            @"artist_name": artist ?: @"",
        });
        YTKACELyricsRequest(URL, ^(id json) {
            NSDictionary *best = nil;
            double bestScore = DBL_MAX;
            if ([json isKindOfClass:NSArray.class]) {
                for (id record in (NSArray *)json) {
                    NSDictionary *lyrics = YTKACELyricsFromRecord(record);
                    if (lyrics == nil) continue;
                    double recordDuration = [record[@"duration"] doubleValue];
                    double score = duration > 0.0 && recordDuration > 0.0
                        ? fabs(recordDuration - duration) : 30.0;
                    if (lyrics[@"synced"] == nil) score += 5.0;
                    if (score < bestScore) { bestScore = score; best = lyrics; }
                }
            }
            // Reject wild duration mismatches: likely a different version.
            if (duration > 0.0 && bestScore > 15.0) best = nil;
            storeAndFinish(best);
        });
    };

    if (album.length != 0 && duration > 0.0 && artist.length != 0) {
        NSURL *URL = YTKACELRCLIBURL(@"get", @{
            @"track_name": title ?: @"",
            @"artist_name": artist ?: @"",
            @"album_name": album ?: @"",
            @"duration": [NSString stringWithFormat:@"%ld", (long)llround(duration)],
        });
        YTKACELyricsRequest(URL, ^(id json) {
            NSDictionary *lyrics = YTKACELyricsFromRecord(json);
            if (lyrics != nil) storeAndFinish(lyrics);
            else search();
        });
    } else {
        search();
    }
}

NSArray<NSDictionary *> *YTKACEParseLyrics(NSDictionary *lyrics) {
    NSMutableArray<NSDictionary *> *lines = [NSMutableArray array];
    NSString *synced = lyrics[@"synced"];
    if ([synced isKindOfClass:NSString.class] && synced.length != 0) {
        NSRegularExpression *regex = [NSRegularExpression
            regularExpressionWithPattern:@"\\[(\\d+):(\\d+(?:\\.\\d+)?)\\]"
            options:0 error:nil];
        for (NSString *rawLine in [synced componentsSeparatedByCharactersInSet:
                NSCharacterSet.newlineCharacterSet]) {
            NSArray<NSTextCheckingResult *> *matches =
                [regex matchesInString:rawLine options:0
                    range:NSMakeRange(0, rawLine.length)];
            if (matches.count == 0) continue;
            NSString *text = [[regex stringByReplacingMatchesInString:rawLine options:0
                range:NSMakeRange(0, rawLine.length) withTemplate:@""]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            for (NSTextCheckingResult *match in matches) {
                double minutes = [[rawLine substringWithRange:[match rangeAtIndex:1]] doubleValue];
                double seconds = [[rawLine substringWithRange:[match rangeAtIndex:2]] doubleValue];
                [lines addObject:@{@"time": @(minutes * 60.0 + seconds),
                                   @"text": text.length != 0 ? text : @"♪"}];
            }
        }
        [lines sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"time"] compare:b[@"time"]];
        }];
        if (lines.count != 0) return lines;
    }
    NSString *plain = lyrics[@"plain"];
    if ([plain isKindOfClass:NSString.class]) {
        for (NSString *rawLine in [plain componentsSeparatedByCharactersInSet:
                NSCharacterSet.newlineCharacterSet]) {
            NSString *text = [rawLine stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet];
            [lines addObject:@{@"time": @(-1.0),
                               @"text": text.length != 0 ? text : @" "}];
        }
    }
    return lines;
}
