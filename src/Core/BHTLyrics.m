//
//  BHTLyrics.m
//  NeoFreeBird
//

#import "Core/BHTLyrics.h"

// LRCLIB asks clients to name themselves in the User-Agent. Nothing about the user goes in it.
static NSString* const kUserAgent = @"NeoFreeBird lyrics (iOS tweak)";

@implementation BHTLyrics

#pragma mark - LRC

+ (void)parseLRC:(NSString*)lrc
           times:(NSArray<NSNumber*>* __autoreleasing*)timesOut
           lines:(NSArray<NSString*>* __autoreleasing*)linesOut {
    NSMutableArray<NSDictionary*>* found = [NSMutableArray array];
    double offset = 0;
    NSRegularExpression* stamp =
        [NSRegularExpression regularExpressionWithPattern:@"^\\[(\\d{1,3}):(\\d{1,2}(?:[.:]\\d{1,3})?)\\]"
                                                  options:0
                                                    error:nil];
    for (NSString* raw in [lrc componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString* line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        // [offset:+250] moves every line; a positive value makes the lyrics come earlier.
        if ([line hasPrefix:@"[offset:"] && [line hasSuffix:@"]"]) {
            offset = [[line substringWithRange:NSMakeRange(8, line.length - 9)] doubleValue] / 1000.0;
            continue;
        }
        // A line can carry several stamps when it is sung more than once: "[00:12.00][01:40.00]".
        NSMutableArray<NSNumber*>* at = [NSMutableArray array];
        NSTextCheckingResult* match;
        while ((match = [stamp firstMatchInString:line options:0 range:NSMakeRange(0, line.length)])) {
            double minutes = [[line substringWithRange:[match rangeAtIndex:1]] doubleValue];
            NSString* secondsText = [[line substringWithRange:[match rangeAtIndex:2]]
                stringByReplacingOccurrencesOfString:@":"
                                          withString:@"."];
            [at addObject:@(minutes * 60 + secondsText.doubleValue)];
            line = [line substringFromIndex:NSMaxRange(match.range)];
        }
        if (at.count == 0) {
            continue; // [ar:], [ti:] and other tags, or plain text
        }
        NSString* words = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        for (NSNumber* time in at) {
            [found addObject:@{@"t" : @(MAX(0, time.doubleValue - offset)), @"s" : words}];
        }
    }
    [found sortWithOptions:NSSortStable
           usingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
               return [a[@"t"] compare:b[@"t"]];
           }];
    NSMutableArray<NSNumber*>* times = [NSMutableArray array];
    NSMutableArray<NSString*>* lines = [NSMutableArray array];
    for (NSDictionary* entry in found) {
        [times addObject:entry[@"t"]];
        [lines addObject:entry[@"s"]];
    }
    if (timesOut) {
        *timesOut = times;
    }
    if (linesOut) {
        *linesOut = lines;
    }
}

#pragma mark - Network

static NSString* Escape(NSString* value) {
    NSMutableCharacterSet* allowed = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [allowed removeCharactersInString:@"&+=?#"];
    return [value ?: @"" stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

static void GetJSON(NSString* path, NSDictionary<NSString*, NSString*>* query,
                    void (^done)(id json, NSInteger status, NSError* error)) {
    NSMutableArray<NSString*>* parts = [NSMutableArray array];
    for (NSString* key in query) {
        [parts addObject:[NSString stringWithFormat:@"%@=%@", key, Escape(query[key])]];
    }
    NSURL* url = [NSURL URLWithString:[NSString stringWithFormat:@"https://lrclib.net%@?%@", path,
                                                                 [parts componentsJoinedByString:@"&"]]];
    if (!url) {
        done(nil, 0, nil);
        return;
    }
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 12;
    [request setValue:kUserAgent forHTTPHeaderField:@"User-Agent"];
    [[[NSURLSession sharedSession]
        dataTaskWithRequest:request
          completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
              NSInteger status = [(NSHTTPURLResponse*)response statusCode];
              id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
              dispatch_async(dispatch_get_main_queue(), ^{
                  done(json, status, error);
              });
          }] resume];
}

static NSString* Synced(id record) {
    if (![record isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    id synced = record[@"syncedLyrics"];
    return [synced isKindOfClass:[NSString class]] && [synced length] > 0 ? synced : nil;
}

// Spotify titles often carry edition notes LRCLIB does not ("Song - Remastered 2011",
// "Song (feat. Someone)"). Used only for the second, looser search.
static NSString* PlainTitle(NSString* title) {
    NSString* t = title ?: @"";
    NSRange dash = [t rangeOfString:@" - "];
    if (dash.location != NSNotFound && dash.location > 0) {
        t = [t substringToIndex:dash.location];
    }
    NSRegularExpression* extra =
        [NSRegularExpression regularExpressionWithPattern:@"\\s*[(\\[](feat\\.?|ft\\.?|with|prod\\.?)[^)\\]]*[)\\]]"
                                                  options:NSRegularExpressionCaseInsensitive
                                                    error:nil];
    t = [extra stringByReplacingMatchesInString:t options:0 range:NSMakeRange(0, t.length) withTemplate:@""];
    t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return t.length ? t : title;
}

+ (void)fetchForTitle:(NSString*)title
               artist:(NSString*)artist
                album:(NSString*)album
             duration:(NSTimeInterval)duration
           completion:(void (^)(NSArray<NSNumber*>* times, NSArray<NSString*>* lines,
                                NSString* note))completion {
    static NSMutableDictionary<NSString*, NSDictionary*>* cache;
    if (!cache) {
        cache = [NSMutableDictionary dictionary];
    }
    NSString* key = [NSString stringWithFormat:@"%@|%@", title ?: @"", artist ?: @""];
    NSDictionary* kept = cache[key];
    if (kept) {
        completion(kept[@"times"], kept[@"lines"], kept[@"note"]);
        return;
    }

    void (^finish)(NSString*, NSString*) = ^(NSString* lrc, NSString* note) {
        NSArray<NSNumber*>* times = nil;
        NSArray<NSString*>* lines = nil;
        if (lrc) {
            [BHTLyrics parseLRC:lrc times:&times lines:&lines];
            if (times.count == 0) {
                times = nil;
                lines = nil;
                note = @"synced text had no timed lines";
            }
        }
        NSMutableDictionary* entry = [NSMutableDictionary dictionaryWithObject:note forKey:@"note"];
        entry[@"times"] = times;
        entry[@"lines"] = lines;
        // A network failure is not kept: the next song check tries again.
        if (![note hasPrefix:@"error"]) {
            cache[key] = entry;
        }
        completion(times, lines, note);
    };

    // First the exact match (LRCLIB wants all four), then a search that picks the closest
    // length among the results that have timed lyrics.
    NSDictionary* exact = @{
        @"track_name" : title ?: @"",
        @"artist_name" : artist ?: @"",
        @"album_name" : album ?: @"",
        @"duration" : [NSString stringWithFormat:@"%.0f", duration],
    };
    GetJSON(@"/api/get", exact, ^(id json, NSInteger status, NSError* error) {
        NSString* lrc = status == 200 ? Synced(json) : nil;
        if (lrc) {
            finish(lrc, @"LRCLIB exact");
            return;
        }
        if (status == 200 && [json isKindOfClass:[NSDictionary class]] && [json[@"instrumental"] boolValue]) {
            finish(nil, @"instrumental");
            return;
        }
        GetJSON(@"/api/search", @{@"track_name" : PlainTitle(title), @"artist_name" : artist ?: @""},
                ^(id results, NSInteger searchStatus, NSError* searchError) {
                    if (searchError || searchStatus >= 500) {
                        finish(nil, [NSString stringWithFormat:@"error: %@",
                                                               searchError.localizedDescription
                                                                   ?: [NSString stringWithFormat:@"HTTP %ld", (long)searchStatus]]);
                        return;
                    }
                    NSString* best = nil;
                    double bestGap = 1e9;
                    if ([results isKindOfClass:[NSArray class]]) {
                        for (id record in results) {
                            NSString* candidate = Synced(record);
                            if (!candidate) {
                                continue;
                            }
                            double gap = duration > 0 && [record[@"duration"] respondsToSelector:@selector(doubleValue)]
                                             ? fabs([record[@"duration"] doubleValue] - duration)
                                             : 0;
                            if (gap < bestGap) {
                                bestGap = gap;
                                best = candidate;
                            }
                        }
                    }
                    // A version more than a few seconds longer or shorter is timed for another cut.
                    if (best && bestGap <= 4) {
                        finish(best, [NSString stringWithFormat:@"LRCLIB search (%.0fs off)", bestGap]);
                    } else {
                        finish(nil, best ? [NSString stringWithFormat:@"only other cuts (%.0fs off)", bestGap]
                                         : @"no synced lyrics");
                    }
                });
    });
}

@end
