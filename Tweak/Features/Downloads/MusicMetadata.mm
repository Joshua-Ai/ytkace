#import "MusicMetadata.h"
#import "DownloadLog.h"
#import "DownloadSponsor.h"

#import <UIKit/UIKit.h>
#import <sys/xattr.h>

static const char *YTKACEMusicAttribute = "com.ytkace.music";

static NSString *YTKACECleaned(NSString *value) {
    NSString *result = value ?: @"";
    // Drop bracketed decorations: (Official Video), [HD], (Lyrics), ...
    static NSRegularExpression *brackets;
    static NSRegularExpression *suffixes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        brackets = [NSRegularExpression regularExpressionWithPattern:
            @"\\s*[\\(\\[][^\\(\\)\\[\\]]*\\b(official|video|audio|lyrics?|hd|hq|4k|"
            @"visualizer|mv|music video|remaster(ed)?|explicit|clean)\\b[^\\(\\)\\[\\]]*[\\)\\]]"
            options:NSRegularExpressionCaseInsensitive error:nil];
        suffixes = [NSRegularExpression regularExpressionWithPattern:
            @"\\s*[-|]\\s*(official\\s+)?(music\\s+)?(video|audio|lyrics?|visualizer)\\s*$"
            options:NSRegularExpressionCaseInsensitive error:nil];
    });
    result = [brackets stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@""];
    result = [suffixes stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:@""];
    result = [result stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@" \t-–—|"]];
    return result.length != 0 ? result : (value ?: @"");
}

NSDictionary<NSString *, NSString *> *YTKACECleanMusicMetadata(
        NSString *rawTitle, NSString *channel) {
    NSString *title = YTKACECleaned(rawTitle);
    NSString *artist = @"";
    NSString *cleanChannel = [channel stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    BOOL topicChannel = [cleanChannel.lowercaseString hasSuffix:@"- topic"];
    if (topicChannel) {
        artist = [[cleanChannel substringToIndex:cleanChannel.length - 7]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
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
        if (artist.length == 0) artist = left;
        // With a Topic channel the title is usually just the song name; a
        // leading "Artist -" matching it is still safe to drop.
        title = right;
        break;
    }
    if (artist.length == 0 && cleanChannel.length != 0) artist = cleanChannel;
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
    for (NSString *key in @[@"title", @"artist", @"album"]) {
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

NSString *YTKACEMusicTitleForURL(NSURL *fileURL) {
    NSString *title = YTKACEStoredMusicMetadata(fileURL)[@"title"];
    if (title.length != 0) return title;
    return fileURL.lastPathComponent.stringByDeletingPathExtension ?: @"";
}

NSString *YTKACEMusicArtistForURL(NSURL *fileURL) {
    NSString *artist = YTKACEStoredMusicMetadata(fileURL)[@"artist"];
    if (artist.length != 0) return artist;
    NSString *channel = YTKACEStoredChannelName(fileURL);
    if ([channel.lowercaseString hasSuffix:@"- topic"]) {
        channel = [[channel substringToIndex:channel.length - 7]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
    return channel.length != 0 ? channel : nil;
}

NSString *YTKACEMusicAlbumForURL(NSURL *fileURL) {
    return YTKACEStoredMusicMetadata(fileURL)[@"album"];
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
// when YouTube Music has nothing, and only on a confident title match.
static void YTKACEFetchITunesArtwork(NSString *title, NSString *artist,
    void (^completion)(NSData *artwork, NSDictionary *metadata)) {
    // (artist may be cleared on retry below)
    NSString *term = artist.length != 0
        ? [NSString stringWithFormat:@"%@ %@", artist, title] : title;
    NSURLComponents *components = [NSURLComponents
        componentsWithString:@"https://itunes.apple.com/search"];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"term" value:term],
        [NSURLQueryItem queryItemWithName:@"entity" value:@"song"],
        [NSURLQueryItem queryItemWithName:@"limit" value:@"5"]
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
        NSDictionary *best = nil;
        for (id item in results) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSString *track = item[@"trackName"];
            if (![track isKindOfClass:NSString.class]) continue;
            if ([track caseInsensitiveCompare:title] == NSOrderedSame) {
                best = item;
                break;
            }
            if (best == nil &&
                [track.lowercaseString containsString:title.lowercaseString]) {
                best = item;
            }
        }
        NSString *artworkURL = best[@"artworkUrl100"];
        if (![artworkURL isKindOfClass:NSString.class] ||
            artworkURL.length == 0) {
            // "Artist, Artist2 Title" searches often miss; retry title-only.
            if (artist.length != 0) {
                YTKACEFetchITunesArtwork(title, @"", completion);
            } else {
                completion(nil, @{});
            }
            return;
        }
        artworkURL = [artworkURL stringByReplacingOccurrencesOfString:@"100x100"
                                                            withString:@"600x600"];
        NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
        if ([best[@"collectionName"] isKindOfClass:NSString.class]) {
            metadata[@"album"] = best[@"collectionName"];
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
                completion(artwork, @{});
            } else {
                fallback();
            }
        });
    }] resume];
}
