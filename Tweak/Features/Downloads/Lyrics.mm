#import "Lyrics.h"
#import "MusicMetadata.h"
#import "DownloadPlaylists.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *YTKACELyricsSafeString(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}
static double YTKACELyricsSafeDouble(id value) {
    return [value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class]
        ? [value doubleValue] : 0.0;
}

static NSString *YTKACELyricsNormalize(NSString *value);

static NSString *YTKACELyricsCacheKey(NSString *title, NSString *artist,
                                      NSString *album,
                                      NSTimeInterval duration) {
    // v4: album is part of identity (same title/artist on two albums can
    // have different lyrics) and fields are normalised, so casing,
    // diacritics and spacing variants share one entry.
    NSString *raw = [NSString stringWithFormat:@"v4|%@|%@|%@|%ld",
        YTKACELyricsNormalize(title), YTKACELyricsNormalize(artist),
        YTKACELyricsNormalize(album), (long)llround(duration)];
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
    // Application Support, not Caches: iOS may purge Caches, which would
    // silently drop the offline lyrics. Old Caches entries are migrated
    // on first read.
    NSURL *support = [NSFileManager.defaultManager
        URLsForDirectory:NSApplicationSupportDirectory
        inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [support URLByAppendingPathComponent:@"YTKACELyrics"
                                          isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir
        withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *url = [dir URLByAppendingPathComponent:
        [key stringByAppendingPathExtension:@"json"]];
    if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
        NSURL *caches = [NSFileManager.defaultManager
            URLsForDirectory:NSCachesDirectory
            inDomains:NSUserDomainMask].firstObject;
        NSURL *old = [[caches URLByAppendingPathComponent:@"YTKACELyrics"
                                               isDirectory:YES]
            URLByAppendingPathComponent:
                [key stringByAppendingPathExtension:@"json"]];
        if ([NSFileManager.defaultManager fileExistsAtPath:old.path]) {
            [NSFileManager.defaultManager copyItemAtURL:old toURL:url
                                                  error:nil];
        }
    }
    return url;
}

static NSDictionary *YTKACELyricsFromRecord(NSDictionary *record) {
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSString *synced = YTKACELyricsSafeString(record[@"syncedLyrics"]);
    NSString *plain = YTKACELyricsSafeString(record[@"plainLyrics"]);
    if ([synced isKindOfClass:NSString.class] && synced.length != 0) result[@"synced"] = synced;
    if ([plain isKindOfClass:NSString.class] && plain.length != 0) result[@"plain"] = plain;
    if ([record[@"instrumental"] isKindOfClass:NSNumber.class] && [record[@"instrumental"] boolValue]) result[@"instrumental"] = @YES;
    return result.count != 0 ? result : nil;
}

// definitive=YES only when the server gave a real answer (200 with valid
// JSON, or 404 = no such record). Transport errors, timeouts, 429 and 5xx
// are transient and must never be negative-cached.
static void YTKACELyricsRequest(NSURL *URL,
                                void (^completion)(id _Nullable json,
                                                   BOOL definitive)) {
    if (URL == nil) { completion(nil, NO); return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:URL
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15.0];
    [request setValue:@"YTKACE-Music/1.1 (https://github.com/Joshua-Ai/ytkace)"
        forHTTPHeaderField:@"User-Agent"];
    [[NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            id json = nil;
            NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
            BOOL definitive = NO;
            if (error == nil && status == 404) {
                definitive = YES;
            } else if (error == nil && data.length != 0 && status == 200) {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                definitive = json != nil;
            }
            completion(json, definitive);
        }] resume];
}

static NSURL *YTKACELRCLIBURL(NSString *path, NSDictionary<NSString *, NSString *> *params) {
    NSURLComponents *components = [NSURLComponents
        componentsWithString:[@"https://lrclib.net/api/" stringByAppendingString:path]];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    for (NSString *name in params) {
        NSString *value = YTKACELyricsSafeString(params[name]);
        if (value.length != 0) {
            [items addObject:[NSURLQueryItem queryItemWithName:name value:value]];
        }
    }
    components.queryItems = items;
    return components.URL;
}


static NSString *YTKACELyricsNormalize(NSString *value) {
    NSString *result = YTKACELyricsSafeString(value).lowercaseString;
    result = [result stringByReplacingOccurrencesOfString:@"- topic" withString:@""];
    NSRegularExpression *noise = [NSRegularExpression
        regularExpressionWithPattern:@"[\\(\\[][^\\(\\)\\[\\]]*[\\)\\]]|\\b(official|video|audio|lyrics?|hd|hq|4k|visualizer|mv|music video|remaster(ed)?|explicit|clean|full song|with lyrics)\\b"
        options:NSRegularExpressionCaseInsensitive error:nil];
    result = [noise stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@" "];
    NSRegularExpression *punct = [NSRegularExpression
        regularExpressionWithPattern:@"[^\\p{L}\\p{M}\\p{N}\\u200c\\u200d]+"
        options:0 error:nil];
    result = [punct stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@" "];
    // Collapse runs of whitespace left by punctuation removal.
    NSRegularExpression *spaces = [NSRegularExpression
        regularExpressionWithPattern:@"\\s+" options:0 error:nil];
    result = [spaces stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@" "];
    // Strip Latin combining diacritics (é -> e) so accented and plain
    // spellings match. Only U+0300-U+036F: Indic vowel signs live in
    // their own blocks and must survive.
    NSString *decomposed = [result decomposedStringWithCanonicalMapping];
    NSMutableString *folded = [NSMutableString stringWithCapacity:decomposed.length];
    for (NSUInteger i = 0; i < decomposed.length; i++) {
        unichar c = [decomposed characterAtIndex:i];
        if (c >= 0x0300 && c <= 0x036F) continue;
        [folded appendString:[NSString stringWithCharacters:&c length:1]];
    }
    return [folded stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
}

static NSString *YTKACELyricsStripFeaturing(NSString *value) {
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:@"\\s*(\\(|\\[)?\\s*(feat\\.?|ft\\.?|featuring)\\b.*$"
        options:NSRegularExpressionCaseInsensitive error:nil];
    NSString *safe = YTKACELyricsSafeString(value);
    return [[regex stringByReplacingMatchesInString:safe options:0
        range:NSMakeRange(0, safe.length) withTemplate:@""]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

// Title/artist variants for old downloads whose filename is a raw video
// title: "Artist - Title | Official Video", "Title (feat. X)", etc.
static NSArray<NSDictionary *> *YTKACELyricsCandidates(NSString *title, NSString *artist) {
    title = YTKACELyricsSafeString(title);
    artist = YTKACELyricsSafeString(artist);
    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
    void (^add)(NSString *, NSString *) = ^(NSString *t, NSString *a) {
        t = [YTKACELyricsSafeString(t) stringByTrimmingCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@" \t-–—|"]];
        a = [[YTKACELyricsSafeString(a) stringByReplacingOccurrencesOfString:@"- Topic" withString:@""]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length == 0) return;
        for (NSDictionary *existing in candidates) {
            if ([existing[@"title"] isEqualToString:t] &&
                [existing[@"artist"] isEqualToString:a ?: @""]) return;
        }
        [candidates addObject:@{@"title": t, @"artist": a ?: @""}];
    };
    NSString *cleanTitle = YTKACELyricsStripFeaturing(title);
    // Drop "| ..." / "• ..." tails common in video titles.
    for (NSString *sep in @[@" | ", @" • ", @" · "]) {
        NSRange range = [cleanTitle rangeOfString:sep];
        if (range.location != NSNotFound && range.location > 0) {
            cleanTitle = [cleanTitle substringToIndex:range.location];
        }
    }
    add(cleanTitle, artist);
    add(YTKACELyricsStripFeaturing(cleanTitle), YTKACELyricsStripFeaturing(artist));
    for (NSString *sep in @[@" - ", @" – ", @" — ", @": "]) {
        NSRange range = [cleanTitle rangeOfString:sep];
        if (range.location == NSNotFound || range.location == 0) continue;
        NSString *left = [cleanTitle substringToIndex:range.location];
        NSString *right = [cleanTitle substringFromIndex:range.location + range.length];
        add(right, left);          // Artist - Title
        add(left, artist);         // Title - Artist / Title: subtitle
        add(right, artist);
    }
    // First comma artist only ("A, B" -> "A") helps LRCLIB exact search.
    NSString *firstArtist = [artist componentsSeparatedByString:@","].firstObject;
    if (firstArtist.length != 0 && ![firstArtist isEqualToString:artist]) {
        add(cleanTitle, firstArtist);
    }
    add(cleanTitle, @"");
    return candidates;
}

// Partial matches must align to whole words ("love" in "glove" is not a
// match) and cover a reasonable share of the longer string.
static BOOL YTKACELyricsWordBoundaryContains(NSString *haystack,
                                             NSString *needle) {
    if (haystack.length == 0 || needle.length == 0) return NO;
    NSString *paddedHay = [NSString stringWithFormat:@" %@ ", haystack];
    NSString *paddedNeedle = [NSString stringWithFormat:@" %@ ", needle];
    if (![paddedHay containsString:paddedNeedle]) return NO;
    double ratio = (double)MIN(haystack.length, needle.length) /
                   (double)MAX(haystack.length, needle.length);
    return ratio >= 0.4;
}

static double YTKACELyricsMatchScore(NSDictionary *record, NSArray *candidates,
                                     NSString *knownArtist, NSString *album,
                                     NSTimeInterval duration) {
    NSString *recordTitle = YTKACELyricsNormalize(record[@"trackName"]);
    NSString *recordArtist = YTKACELyricsNormalize(record[@"artistName"]);
    NSString *recordAlbum = YTKACELyricsNormalize(record[@"albumName"]);
    NSString *wantedAlbum = YTKACELyricsNormalize(album);
    NSString *known = YTKACELyricsNormalize(knownArtist);
    double best = DBL_MAX;
    for (NSDictionary *candidate in candidates) {
        NSString *title = YTKACELyricsNormalize(candidate[@"title"]);
        NSString *artist = YTKACELyricsNormalize(candidate[@"artist"]);
        if (title.length == 0 || recordTitle.length == 0) continue;
        double score;
        if ([recordTitle isEqualToString:title]) score = 0.0;
        else if (YTKACELyricsWordBoundaryContains(recordTitle, title) ||
                 YTKACELyricsWordBoundaryContains(title, recordTitle)) score = 8.0;
        else continue;
        // An empty-artist candidate must not erase a known artist: score
        // it against the known artist instead of skipping the penalty.
        NSString *effectiveArtist = artist.length != 0 ? artist : known;
        if (effectiveArtist.length != 0) {
            if (recordArtist.length == 0) score += 6.0;
            else if ([recordArtist isEqualToString:effectiveArtist]) score += 0.0;
            else if (YTKACELyricsWordBoundaryContains(recordArtist, effectiveArtist) ||
                     YTKACELyricsWordBoundaryContains(effectiveArtist, recordArtist)) score += 4.0;
            else score += 18.0;
        }
        if (wantedAlbum.length != 0 && recordAlbum.length != 0 &&
            ![recordAlbum isEqualToString:wantedAlbum] &&
            !YTKACELyricsWordBoundaryContains(recordAlbum, wantedAlbum) &&
            !YTKACELyricsWordBoundaryContains(wantedAlbum, recordAlbum)) {
            score += 12.0;
        }
        double recordDuration = YTKACELyricsSafeDouble(record[@"duration"]);
        if (duration > 0.0 && recordDuration > 0.0) {
            score += MIN(fabs(recordDuration - duration), 60.0);
        } else {
            score += 10.0;
        }
        if (score < best) best = score;
    }
    return best;
}

void YTKACEFetchLyrics(NSString *title, NSString *artist, NSString *album,
                       NSTimeInterval duration,
                       void (^completion)(NSDictionary *lyrics)) {
    title = YTKACELyricsSafeString(title);
    artist = YTKACELyricsSafeString(artist);
    album = YTKACELyricsSafeString(album);
    if (!isfinite(duration) || duration < 0.0) duration = 0.0;
    void (^finish)(NSDictionary *) = ^(NSDictionary *lyrics) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(lyrics); });
    };
    if (title.length == 0) { finish(nil); return; }

    NSString *key = YTKACELyricsCacheKey(title, artist, album, duration);
    NSURL *cacheURL = YTKACELyricsCacheURL(key);
    NSData *cached = [NSData dataWithContentsOfURL:cacheURL];
    if (cached.length != 0) {
        NSDictionary *entry = [NSJSONSerialization JSONObjectWithData:cached options:0 error:nil];
        if ([entry isKindOfClass:NSDictionary.class]) {
            NSDictionary *lyrics = entry[@"lyrics"];
            if ([lyrics isKindOfClass:NSDictionary.class] && lyrics.count != 0) {
                NSMutableDictionary *safeLyrics = [NSMutableDictionary dictionary];
                if (YTKACELyricsSafeString(lyrics[@"synced"]).length != 0) safeLyrics[@"synced"] = lyrics[@"synced"];
                if (YTKACELyricsSafeString(lyrics[@"plain"]).length != 0) safeLyrics[@"plain"] = lyrics[@"plain"];
                if ([lyrics[@"instrumental"] isKindOfClass:NSNumber.class]) safeLyrics[@"instrumental"] = lyrics[@"instrumental"];
                if (safeLyrics.count != 0) { finish(safeLyrics); return; }
            }
            NSTimeInterval age = NSDate.date.timeIntervalSince1970 -
                YTKACELyricsSafeDouble(entry[@"fetchedAt"]);
            if (age < 7.0 * 24.0 * 3600.0) { finish(nil); return; }
        }
    }

    __block BOOL sawDefinitive = NO;
    __block BOOL sawTransient = NO;
    void (^storeAndFinish)(NSDictionary *) = ^(NSDictionary *lyrics) {
        // Cache hits always; cache a miss only when the server
        // definitively said no-match and nothing failed transiently.
        if (lyrics != nil || (sawDefinitive && !sawTransient)) {
            NSDictionary *entry = @{
                @"fetchedAt": @(NSDate.date.timeIntervalSince1970),
                @"lyrics": lyrics ?: @{},
            };
            NSData *data = [NSJSONSerialization dataWithJSONObject:entry options:0 error:nil];
            [data writeToURL:cacheURL atomically:YES];
        }
        finish(lyrics);
    };

    NSArray<NSDictionary *> *candidates = YTKACELyricsCandidates(title, artist);
    if (candidates.count == 0) { finish(nil); return; }
    __block NSDictionary *bestLyrics = nil;
    __block double bestScore = DBL_MAX;
    __block BOOL searchFinished = NO;
    void (^consider)(id, BOOL) = ^(id json, BOOL definitive) {
        if (definitive) sawDefinitive = YES; else sawTransient = YES;
        NSArray *records = [json isKindOfClass:NSArray.class] ? json
            : ([json isKindOfClass:NSDictionary.class] ? @[json] : @[]);
        for (id record in records) {
            if (![record isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *lyrics = YTKACELyricsFromRecord(record);
            if (lyrics == nil) continue;
            double score = YTKACELyricsMatchScore(record, candidates, artist,
                                                  album, duration);
            if (score == DBL_MAX) continue;
            if (lyrics[@"synced"] == nil) score += 5.0;
            if (score < bestScore) { bestScore = score; bestLyrics = lyrics; }
        }
    };
    // Try each candidate (exact get, then search), then a free-text
    // q search; stop early on a confident synced match.
    NSMutableDictionary *candidateHolder = [NSMutableDictionary dictionary];
    void (^finishSearch)(void) = ^{
        if (searchFinished) return;
        searchFinished = YES;
        // Accept exact-title matches even if duration differs more
        // (intros/outros in downloaded audio); reject weak matches.
        if (bestScore > 45.0) bestLyrics = nil;
        // Defer releasing the recursive block: finishSearch is often
        // called from inside that very block (deep candidate searches,
        // common for Malayalam titles with no early match), and
        // removing it synchronously could free it mid-execution.
        dispatch_async(dispatch_get_main_queue(), ^{
            [candidateHolder removeAllObjects];
        });
        storeAndFinish(bestLyrics);
    };
    void (^tryCandidate)(NSUInteger) = ^(NSUInteger index) {
        if (bestScore <= 12.0 && bestLyrics[@"synced"] != nil) {
            finishSearch();
            return;
        }
        if (index >= candidates.count) {
            // Already have an acceptable match; a free-text q search can
            // only risk replacing it with a weaker guess.
            if (bestLyrics != nil && bestScore <= 45.0) {
                finishSearch();
                return;
            }
            NSDictionary *first = candidates.firstObject;
            NSString *query = [NSString stringWithFormat:@"%@ %@",
                first[@"artist"] ?: @"", first[@"title"] ?: @""];
            NSURL *URL = YTKACELRCLIBURL(@"search", @{@"q": query});
            YTKACELyricsRequest(URL, ^(id json, BOOL definitive) {
                consider(json, definitive);
                finishSearch();
            });
            return;
        }
        NSDictionary *candidate = candidates[index];
        NSURL *URL = YTKACELRCLIBURL(@"search", @{
            @"track_name": candidate[@"title"] ?: @"",
            @"artist_name": candidate[@"artist"] ?: @"",
        });
        YTKACELyricsRequest(URL, ^(id json, BOOL definitive) {
            consider(json, definitive);
            void (^next)(NSUInteger) = [candidateHolder[@"block"] copy];
            if (next != nil) next(index + 1);
        });
    };
    candidateHolder[@"block"] = [tryCandidate copy];
    void (^search)(void) = ^{ tryCandidate(0); };

    if (album.length != 0 && duration > 0.0 && artist.length != 0) {
        NSURL *URL = YTKACELRCLIBURL(@"get", @{
            @"track_name": candidates.firstObject[@"title"] ?: title ?: @"",
            @"artist_name": candidates.firstObject[@"artist"] ?: artist ?: @"",
            @"album_name": album ?: @"",
            @"duration": [NSString stringWithFormat:@"%ld", (long)llround(duration)],
        });
        YTKACELyricsRequest(URL, ^(id json, BOOL definitive) {
            consider(json, definitive);
            // Early exit only on a confident SYNCED match; a plain-only
            // exact hit still deserves the search for synced lines.
            if (bestLyrics[@"synced"] != nil && bestScore <= 12.0) finishSearch();
            else search();
        });
    } else {
        search();
    }
}

NSArray<NSDictionary *> *YTKACEParseLyrics(NSDictionary *lyrics) {
    NSMutableArray<NSDictionary *> *lines = [NSMutableArray array];
    NSString *synced = YTKACELyricsSafeString(lyrics[@"synced"]);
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
    NSString *plain = YTKACELyricsSafeString(lyrics[@"plain"]);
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


// Returns YES for scripts the Aa toggle romanises. Malayalam has a
// hand-written table below; the rest go through NSStringTransformToLatin
// with a letter-table fallback so no native character is ever left behind.
static BOOL YTKACEIsRomanisableScript(unichar c) {
    return (c >= 0x0900 && c <= 0x097F) || // Devanagari (Hindi)
           (c >= 0x0980 && c <= 0x09FF) || // Bengali
           (c >= 0x0A00 && c <= 0x0A7F) || // Gurmukhi (Punjabi)
           (c >= 0x0A80 && c <= 0x0AFF) || // Gujarati
           (c >= 0x0B00 && c <= 0x0B7F) || // Odia
           (c >= 0x0B80 && c <= 0x0BFF) || // Tamil
           (c >= 0x0C00 && c <= 0x0C7F) || // Telugu
           (c >= 0x0C80 && c <= 0x0CFF) || // Kannada
           (c >= 0x0D00 && c <= 0x0D7F) || // Malayalam
           (c >= 0x0600 && c <= 0x06FF) || // Arabic / Urdu
           (c >= 0x0750 && c <= 0x077F) ||
           (c >= 0x08A0 && c <= 0x08FF) ||
           (c >= 0xFB50 && c <= 0xFDFF) ||
           (c >= 0xFE70 && c <= 0xFEFF);
}

static BOOL YTKACEContainsRomanisableScript(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        if (YTKACEIsRomanisableScript([text characterAtIndex:i])) return YES;
    }
    return NO;
}

// Last-resort letter map for anything NSStringTransformToLatin leaves
// unconverted (mainly Urdu/Arabic letters and Indic signs), so a line
// can never come back still written in its original script.
static NSString *YTKACEScrubRemainingScript(NSString *text) {
    static NSDictionary<NSNumber *, NSString *> *letters;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        letters = @{
            @0x0627:@"a", @0x0622:@"aa", @0x0623:@"a", @0x0625:@"i",
            @0x0626:@"y", @0x0624:@"w", @0x0621:@"", @0x0628:@"b",
            @0x067E:@"p", @0x062A:@"t", @0x0679:@"t", @0x062B:@"s",
            @0x062C:@"j", @0x0686:@"ch", @0x062D:@"h", @0x062E:@"kh",
            @0x062F:@"d", @0x0688:@"d", @0x0630:@"z", @0x0631:@"r",
            @0x0691:@"r", @0x0632:@"z", @0x0698:@"zh", @0x0633:@"s",
            @0x0634:@"sh", @0x0635:@"s", @0x0636:@"z", @0x0637:@"t",
            @0x0638:@"z", @0x0639:@"", @0x063A:@"gh", @0x0641:@"f",
            @0x0642:@"q", @0x0643:@"k", @0x06A9:@"k", @0x06AF:@"g",
            @0x0644:@"l", @0x0645:@"m", @0x0646:@"n", @0x06BA:@"n",
            @0x0648:@"o", @0x06C1:@"h", @0x06BE:@"h", @0x0629:@"h",
            @0x06CC:@"y", @0x064A:@"y", @0x06D2:@"e", @0x0649:@"a",
            @0x064E:@"a", @0x064F:@"u", @0x0650:@"i", @0x0651:@"",
            @0x0652:@"", @0x0670:@"aa", @0x0640:@"", @0x06D4:@"e",
            @0x0660:@"0", @0x0661:@"1", @0x0662:@"2", @0x0663:@"3",
            @0x0664:@"4", @0x0665:@"5", @0x0666:@"6", @0x0667:@"7",
            @0x0668:@"8", @0x0669:@"9", @0x06F0:@"0", @0x06F1:@"1",
            @0x06F2:@"2", @0x06F3:@"3", @0x06F4:@"4", @0x06F5:@"5",
            @0x06F6:@"6", @0x06F7:@"7", @0x06F8:@"8", @0x06F9:@"9"
        };
    });
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (!YTKACEIsRomanisableScript(c)) {
            [out appendString:[NSString stringWithCharacters:&c length:1]];
            continue;
        }
        NSString *mapped = letters[@(c)];
        if (mapped != nil) { [out appendString:mapped]; continue; }
        // Indic digits in any block sit at offset 0x66-0x6F / 0x6E-0x77
        // style positions; the low nibble is the digit for the common
        // blocks, otherwise drop combining marks rather than leak script.
        NSUInteger block = c & 0xFF80;
        if ((c & 0x7F) >= 0x66 && (c & 0x7F) <= 0x6F &&
            block >= 0x0900 && block <= 0x0D00) {
            [out appendFormat:@"%lu", (unsigned long)((c & 0x7F) - 0x66)];
        }
        // Anything else still in a native block is a combining sign the
        // transform already accounted for; never emit it raw.
    }
    return out;
}

NSString *YTKACERomanisedMalayalam(NSString *text) {
    if (text.length == 0) return nil;
    static NSDictionary<NSNumber *, NSString *> *stems;
    static NSDictionary<NSNumber *, NSString *> *vowels;
    static NSDictionary<NSNumber *, NSString *> *signs;
    static NSDictionary<NSNumber *, NSString *> *trailing;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        stems = @{
            @0x0D15:@"k", @0x0D16:@"kh", @0x0D17:@"g", @0x0D18:@"gh",
            @0x0D19:@"ng", @0x0D1A:@"ch", @0x0D1B:@"chh", @0x0D1C:@"j",
            @0x0D1D:@"jh", @0x0D1E:@"nj", @0x0D1F:@"t", @0x0D20:@"th",
            @0x0D21:@"d", @0x0D22:@"dh", @0x0D23:@"n", @0x0D24:@"th",
            @0x0D25:@"thh", @0x0D26:@"d", @0x0D27:@"dh", @0x0D28:@"n",
            @0x0D2A:@"p", @0x0D2B:@"ph", @0x0D2C:@"b", @0x0D2D:@"bh",
            @0x0D2E:@"m", @0x0D2F:@"y", @0x0D30:@"r", @0x0D32:@"l",
            @0x0D35:@"v", @0x0D36:@"sh", @0x0D37:@"sh", @0x0D38:@"s",
            @0x0D39:@"h", @0x0D33:@"l", @0x0D34:@"zh", @0x0D31:@"r",
            @0x0D29:@"n", @0x0D3A:@"t"
        };
        vowels = @{
            @0x0D05:@"a", @0x0D06:@"aa", @0x0D07:@"i", @0x0D08:@"ee",
            @0x0D09:@"u", @0x0D0A:@"oo", @0x0D0B:@"ru", @0x0D0C:@"lu",
            @0x0D0E:@"e", @0x0D0F:@"ae", @0x0D10:@"ai", @0x0D12:@"o",
            @0x0D13:@"o", @0x0D14:@"au", @0x0D60:@"ru", @0x0D61:@"lu"
        };
        // Dependent vowel signs only. Anusvara/visarga live in `trailing`
        // so they append AFTER the vowel instead of replacing it
        // (കാം = kaam, not km; കം = kam, not km).
        signs = @{
            @0x0D3E:@"aa", @0x0D3F:@"i", @0x0D40:@"ee", @0x0D41:@"u",
            @0x0D42:@"oo", @0x0D43:@"ru", @0x0D44:@"ru", @0x0D46:@"e",
            @0x0D47:@"ae", @0x0D48:@"ai", @0x0D4A:@"o", @0x0D4B:@"o",
            @0x0D4C:@"au", @0x0D57:@"au", @0x0D62:@"lu", @0x0D63:@"lu"
        };
        trailing = @{
            @0x0D01:@"m", @0x0D02:@"m", @0x0D03:@"h", @0x0D3B:@"",
            @0x0D3C:@"", @0x0D3D:@"'", @0x0D4E:@"r"
        };
    });
    // Compose decomposed two-part vowel signs some lyric sources use:
    // െ+ാ = ൊ (o), േ+ാ = ോ (o), െ+ൗ = ൌ (au).
    text = [text stringByReplacingOccurrencesOfString:@"\u0D46\u0D3E"
                                           withString:@"\u0D4A"];
    text = [text stringByReplacingOccurrencesOfString:@"\u0D47\u0D3E"
                                           withString:@"\u0D4B"];
    text = [text stringByReplacingOccurrencesOfString:@"\u0D46\u0D57"
                                           withString:@"\u0D4C"];
    NSMutableString *out = [NSMutableString string];
    BOOL found = NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        NSString *stem = stems[@(c)];
        if (stem != nil) {
            found = YES;
            unichar next = i + 1 < text.length ? [text characterAtIndex:i + 1] : 0;
            if (next == 0x0D4D) { // virama: conjunct or chillu, no vowel
                [out appendString:stem];
                i++;
                // Old-style chillu: consonant + virama + ZWJ. ZWNJ marks
                // an explicit virama. Either way nothing more to emit.
                if (i + 1 < text.length) {
                    unichar after = [text characterAtIndex:i + 1];
                    if (after == 0x200D || after == 0x200C) i++;
                }
            } else if (signs[@(next)] != nil) {
                [out appendString:stem];
                [out appendString:signs[@(next)]];
                i++;
            } else {
                [out appendString:stem];
                [out appendString:@"a"];
            }
            // Trailing anusvara/visarga/etc. after the syllable.
            while (i + 1 < text.length &&
                   trailing[@([text characterAtIndex:i + 1])] != nil) {
                i++;
                [out appendString:trailing[@([text characterAtIndex:i])]];
            }
            continue;
        }
        NSString *vowel = vowels[@(c)];
        if (vowel != nil) {
            found = YES;
            [out appendString:vowel];
            while (i + 1 < text.length &&
                   trailing[@([text characterAtIndex:i + 1])] != nil) {
                i++;
                [out appendString:trailing[@([text characterAtIndex:i])]];
            }
            continue;
        }
        if (signs[@(c)] != nil) { // standalone vowel sign
            found = YES;
            [out appendString:signs[@(c)]];
            continue;
        }
        if (trailing[@(c)] != nil) {
            found = YES;
            [out appendString:trailing[@(c)]];
            continue;
        }
        if (c >= 0x0D66 && c <= 0x0D6F) { // Malayalam digits
            found = YES;
            [out appendFormat:@"%d", (int)(c - 0x0D66)];
            continue;
        }
        switch (c) { // chillu letters and traditional number signs
            case 0x0D7A: [out appendString:@"n"]; found = YES; continue;
            case 0x0D7B: [out appendString:@"n"]; found = YES; continue;
            case 0x0D7C: [out appendString:@"r"]; found = YES; continue;
            case 0x0D7D: [out appendString:@"l"]; found = YES; continue;
            case 0x0D7E: [out appendString:@"l"]; found = YES; continue;
            case 0x0D7F: [out appendString:@"k"]; found = YES; continue;
            case 0x0D70: [out appendString:@"10"]; found = YES; continue;
            case 0x0D71: [out appendString:@"100"]; found = YES; continue;
            case 0x0D72: [out appendString:@"1000"]; found = YES; continue;
            case 0x0D73: [out appendString:@"1/4"]; found = YES; continue;
            case 0x0D74: [out appendString:@"1/2"]; found = YES; continue;
            case 0x0D75: [out appendString:@"3/4"]; found = YES; continue;
            case 0x0D76: [out appendString:@"1/16"]; found = YES; continue;
            case 0x0D77: [out appendString:@"1/8"]; found = YES; continue;
            case 0x0D78: [out appendString:@"3/16"]; found = YES; continue;
            case 0x0D79: found = YES; continue; // date mark
            case 0x0D4D: case 0x200D: case 0x200C: continue;
            default: break;
        }
        if (c >= 0x0D00 && c <= 0x0D7F) {
            // Unassigned/reserved Malayalam code point: mark found and
            // drop it rather than leaking native script into the result.
            found = YES;
            continue;
        }
        [out appendString:[NSString stringWithCharacters:&c length:1]];
    }
    if (!found) return nil;
    NSString *result = [out stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    return result.length != 0 ? result : nil;
}

NSString *YTKACERomanisedLyrics(NSString *text) {
    if (text.length == 0) return nil;
    if (!YTKACEContainsRomanisableScript(text)) return nil;
    // Malayalam keeps the familiar custom spelling (Ethu kaari raavilum).
    // Run it first even on mixed lines, then romanise whatever other
    // script remains in the same line instead of returning it raw.
    NSString *result = YTKACERomanisedMalayalam(text) ?: text;
    if (YTKACEContainsRomanisableScript(result)) {
        NSString *latin = [result stringByApplyingTransform:NSStringTransformToLatin
                                                    reverse:NO];
        if (latin.length != 0) result = latin;
    }
    if (YTKACEContainsRomanisableScript(result)) {
        // Transform left something behind (common for Urdu): second
        // pass, then the letter-table scrub guarantees no native
        // character survives into the displayed line.
        NSString *latin = [result stringByApplyingTransform:NSStringTransformToLatin
                                                    reverse:NO];
        if (latin.length != 0) result = latin;
        result = YTKACEScrubRemainingScript(result);
    }
    // Plain English letters are easier to sing along to than diacritics
    // (aa not ā, sh not ṣ), so strip the marks transliteration adds.
    NSString *plain = [result stringByApplyingTransform:NSStringTransformStripDiacritics
                                                reverse:NO];
    if (plain.length != 0) result = plain;
    result = [result stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    if (result.length == 0) return nil;
    // Capitalise the first letter, wherever it sits.
    for (NSUInteger i = 0; i < result.length; i++) {
        unichar c = [result characterAtIndex:i];
        if ([NSCharacterSet.letterCharacterSet characterIsMember:c]) {
            result = [[result substringToIndex:i] stringByAppendingString:
                [[[result substringWithRange:NSMakeRange(i, 1)] uppercaseString]
                    stringByAppendingString:[result substringFromIndex:i + 1]]];
            break;
        }
    }
    return result;
}

// MARK: - Automatic offline lyrics

static NSMutableSet<NSString *> *YTKACELyricsAutoAttempted(void) {
    static NSMutableSet<NSString *> *attempted;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ attempted = [NSMutableSet set]; });
    return attempted;
}

static NSMutableArray<NSURL *> *YTKACELyricsAutoQueue(void) {
    static NSMutableArray<NSURL *> *queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = [NSMutableArray array]; });
    return queue;
}

static BOOL YTKACELyricsAutoRunning = NO;

static void YTKACELyricsAutoStep(void) {
    NSURL *fileURL = nil;
    @synchronized (YTKACELyricsAutoQueue()) {
        if (YTKACELyricsAutoQueue().count == 0) {
            YTKACELyricsAutoRunning = NO;
            return;
        }
        fileURL = YTKACELyricsAutoQueue().firstObject;
        [YTKACELyricsAutoQueue() removeObjectAtIndex:0];
    }
    NSDictionary *meta = YTKACEDisplayMusicMetadata(fileURL);
    NSString *title = meta[@"title"] ?: YTKACEMusicTitleForURL(fileURL);
    NSTimeInterval duration =
        [YTKACECachedMediaInfo(fileURL)[@"duration"] doubleValue];
    YTKACEFetchLyrics(title, meta[@"artist"], meta[@"album"], duration,
        ^(__unused NSDictionary *lyrics) {
            // Small breather between songs so a big library does not
            // hammer LRCLIB; cached songs still pass through quickly.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                YTKACELyricsAutoStep();
            });
        });
}

void YTKACEAutoDownloadLyricsForSong(NSURL *fileURL) {
    if (fileURL == nil) return;
    NSDictionary *meta = YTKACEDisplayMusicMetadata(fileURL);
    // Key includes the metadata the lyrics cache is keyed by, so a song
    // whose album/artist lands after download is retried with the final
    // identity, while repeat triggers for the same identity are skipped.
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%@",
        fileURL.path, meta[@"title"] ?: @"", meta[@"artist"] ?: @"",
        meta[@"album"] ?: @""];
    BOOL shouldStart = NO;
    @synchronized (YTKACELyricsAutoQueue()) {
        if ([YTKACELyricsAutoAttempted() containsObject:key]) return;
        [YTKACELyricsAutoAttempted() addObject:key];
        [YTKACELyricsAutoQueue() addObject:fileURL];
        if (!YTKACELyricsAutoRunning) {
            YTKACELyricsAutoRunning = YES;
            shouldStart = YES;
        }
    }
    if (shouldStart) {
        dispatch_async(dispatch_get_main_queue(), ^{
            YTKACELyricsAutoStep();
        });
    }
}

void YTKACEAutoDownloadLyricsForAllSongs(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (NSURL *fileURL in YTKACEDownloadedMediaFiles(@[@"Audio"])) {
            YTKACEAutoDownloadLyricsForSong(fileURL);
        }
    });
}
