//
//  BHTLyrics.m
//  NeoFreeBird
//

#import "Core/BHTLyrics.h"

@implementation BHTLyricWord
@end

@implementation BHTLyricLine
@end

// A cut more than this many seconds longer or shorter than Spotify's is timed for another
// recording (live, sped up, radio edit), so its lines would fall off the beat.
static const NSTimeInterval kLengthSlack = 4;
static const NSTimeInterval kTimeout = 8;

#pragma mark - Small helpers

static BOOL IsString(id value) {
    return [value isKindOfClass:[NSString class]] && [value length] > 0;
}

static BOOL Truthy(id value) {
    return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

static double Number(id value) {
    return [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0;
}

// Follows keys through nested dictionaries; keys are split on "/" since some contain dots.
static id Dig(id value, NSString* path) {
    for (NSString* key in [path componentsSeparatedByString:@"/"]) {
        if (![value isKindOfClass:[NSDictionary class]]) {
            return nil;
        }
        value = value[key];
    }
    return value;
}

static id JSONFrom(id value) {
    if ([value isKindOfClass:[NSString class]]) {
        value = [value dataUsingEncoding:NSUTF8StringEncoding];
    }
    return [value isKindOfClass:[NSData class]] ? [NSJSONSerialization JSONObjectWithData:value options:0 error:nil]
                                                : nil;
}

// "83.2", "1:23.2", "00:01:23.200", "83.2s", "500ms" -> seconds; -1 when unreadable.
static NSTimeInterval ClockTime(NSString* text) {
    if (!IsString(text)) {
        return -1;
    }
    NSString* t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([t hasSuffix:@"ms"]) {
        return [[t substringToIndex:t.length - 2] doubleValue] / 1000.0;
    }
    if ([t hasSuffix:@"s"]) {
        t = [t substringToIndex:t.length - 1];
    }
    double total = 0;
    for (NSString* part in [t componentsSeparatedByString:@":"]) {
        if (part.length == 0) {
            return -1;
        }
        total = total * 60 + part.doubleValue;
    }
    return total;
}

// Scripts written without spaces: each timed piece is its own word, joined to the one before.
static BOOL Unspaced(NSString* text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if ((c >= 0x3040 && c <= 0x30FF) || (c >= 0x3400 && c <= 0x9FFF) || (c >= 0xF900 && c <= 0xFAFF)) {
            return YES;
        }
    }
    return NO;
}

static NSString* LineText(NSArray<BHTLyricWord*>* words) {
    NSMutableString* text = [NSMutableString string];
    for (BHTLyricWord* word in words) {
        if (text.length && !word.joined) {
            [text appendString:@" "];
        }
        [text appendString:word.text];
    }
    return text;
}

static NSArray<BHTLyricLine*>* Sorted(NSArray<BHTLyricLine*>* lines) {
    return [lines sortedArrayWithOptions:NSSortStable
                         usingComparator:^NSComparisonResult(BHTLyricLine* a, BHTLyricLine* b) {
                             return a.start < b.start ? NSOrderedAscending
                                                      : (a.start > b.start ? NSOrderedDescending : NSOrderedSame);
                         }];
}

static BOOL HasWords(NSArray<BHTLyricLine*>* lines) {
    for (BHTLyricLine* line in lines) {
        if (line.words.count) {
            return YES;
        }
    }
    return NO;
}


// Apple Music's TTML: <p begin end> per line, and when timed by word, <span begin end> per
// word (or syllable) inside it; whitespace between spans separates words. Background vocals
// (ttm:role="x-bg") are left out of the line, and anything outside <body> (translations,
// credits) is ignored.
@interface BHTTTMLReader : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableArray<BHTLyricLine*>* lines;
@end

@implementation BHTTTMLReader {
    BOOL _inBody;
    BHTLyricLine* _line;
    NSMutableArray<BHTLyricWord*>* _words;
    NSMutableString* _plain;
    NSMutableArray<NSString*>* _spans; // "word", "bg" or "other" for each open span
    BHTLyricWord* _word;
    NSMutableString* _wordText;
    BOOL _spaceBefore;
}

static NSString* Attribute(NSDictionary* attributes, NSString* name) {
    for (NSString* key in attributes) {
        if ([key isEqualToString:name] || [key hasSuffix:[@":" stringByAppendingString:name]]) {
            return attributes[key];
        }
    }
    return nil;
}

- (BOOL)inBackground {
    return [_spans containsObject:@"bg"];
}

- (void)parser:(NSXMLParser*)parser
    didStartElement:(NSString*)name
       namespaceURI:(NSString*)uri
      qualifiedName:(NSString*)qName
         attributes:(NSDictionary<NSString*, NSString*>*)attributes {
    NSString* local = [[name componentsSeparatedByString:@":"] lastObject];
    if ([local isEqualToString:@"body"]) {
        _inBody = YES;
    } else if (_inBody && [local isEqualToString:@"p"]) {
        _line = [BHTLyricLine new];
        _line.start = ClockTime(Attribute(attributes, @"begin"));
        _line.end = MAX(0, ClockTime(Attribute(attributes, @"end")));
        _words = [NSMutableArray array];
        _plain = [NSMutableString string];
        _spans = [NSMutableArray array];
        _spaceBefore = NO;
    } else if (_line && [local isEqualToString:@"span"]) {
        NSString* role = Attribute(attributes, @"role");
        NSString* begin = Attribute(attributes, @"begin");
        if ([role isEqualToString:@"x-bg"] || [self inBackground]) {
            [_spans addObject:@"bg"];
        } else if (begin && !_word) {
            [_spans addObject:@"word"];
            _word = [BHTLyricWord new];
            _word.start = ClockTime(begin);
            _word.end = MAX(0, ClockTime(Attribute(attributes, @"end")));
            _wordText = [NSMutableString string];
        } else {
            [_spans addObject:@"other"];
        }
    }
}

- (void)parser:(NSXMLParser*)parser foundCharacters:(NSString*)string {
    if (!_line || [self inBackground]) {
        return;
    }
    if (_word) {
        [_wordText appendString:string];
        return;
    }
    NSString* trimmed = [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        _spaceBefore = YES;
    }
    [_plain appendString:string];
}

- (void)parser:(NSXMLParser*)parser
    didEndElement:(NSString*)name
     namespaceURI:(NSString*)uri
    qualifiedName:(NSString*)qName {
    NSString* local = [[name componentsSeparatedByString:@":"] lastObject];
    if ([local isEqualToString:@"body"]) {
        _inBody = NO;
    } else if (_line && [local isEqualToString:@"span"] && _spans.count) {
        NSString* kind = _spans.lastObject;
        [_spans removeLastObject];
        if ([kind isEqualToString:@"word"] && _word) {
            NSString* text = [_wordText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (text.length && _word.start >= 0) {
                _word.text = text;
                _word.joined = _words.count > 0 && !_spaceBefore &&
                               ![_wordText hasPrefix:@" "];
                [_words addObject:_word];
                _spaceBefore = [_wordText hasSuffix:@" "];
            }
            _word = nil;
        }
    } else if (_line && [local isEqualToString:@"p"]) {
        NSString* text = _words.count ? LineText(_words)
                                      : [_plain stringByTrimmingCharactersInSet:
                                                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (_words.count && _line.start < 0) {
            _line.start = _words.firstObject.start;
        }
        if (text.length && _line.start >= 0) {
            _line.text = text;
            _line.words = _words.count ? _words : nil;
            if (_words.count && _line.end <= 0) {
                _line.end = _words.lastObject.end;
            }
            [self.lines addObject:_line];
        }
        _line = nil;
        _word = nil;
    }
}

@end


#pragma mark - Network

typedef void (^BHTLyricsDone)(NSArray<BHTLyricLine*>* lines, NSString* detail, BOOL networkFailed);

static NSString* const kUserAgent = @"NeoFreeBird lyrics (iOS tweak)";

static NSURL* URLWith(NSString* base, NSDictionary<NSString*, NSString*>* query) {
    NSURLComponents* url = [NSURLComponents componentsWithString:base];
    NSMutableArray<NSURLQueryItem*>* items = [NSMutableArray arrayWithArray:url.queryItems ?: @[]];
    for (NSString* key in query) {
        [items addObject:[NSURLQueryItem queryItemWithName:key value:query[key]]];
    }
    url.queryItems = items;
    // NSURLComponents leaves "+" as is, which servers read as a space.
    url.percentEncodedQuery = [url.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    return url.URL;
}

static void Fetch(NSURL* url, NSDictionary<NSString*, NSString*>* headers,
                  void (^done)(NSData* data, NSInteger status, NSError* error)) {
    if (!url) {
        done(nil, 0, [NSError errorWithDomain:@"com.neofreebird.lyrics" code:1 userInfo:nil]);
        return;
    }
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:kTimeout];
    [request setValue:kUserAgent forHTTPHeaderField:@"User-Agent"];
    for (NSString* key in headers) {
        [request setValue:headers[key] forHTTPHeaderField:key];
    }
    [[[NSURLSession sharedSession]
        dataTaskWithRequest:request
          completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
              NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
                                     ? [(NSHTTPURLResponse*)response statusCode]
                                     : 0;
              dispatch_async(dispatch_get_main_queue(), ^{
                  done(data, status, error);
              });
          }] resume];
}

static BOOL Failed(NSInteger status, NSError* error) {
    return error != nil || status == 0 || status == 429 || status >= 500;
}

static NSString* Failure(NSInteger status, NSError* error) {
    return error ? [NSString stringWithFormat:@"error %ld", (long)error.code]
                 : [NSString stringWithFormat:@"HTTP %ld", (long)status];
}

@interface BHTLyricsQuery : NSObject
@property (nonatomic, copy) NSString* trackID;
@property (nonatomic, copy) NSString* isrc;
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* artist;
@property (nonatomic, copy) NSString* album;
@property (nonatomic, assign) NSTimeInterval duration;
@end

@implementation BHTLyricsQuery
@end

static NSString* Seconds(NSTimeInterval duration) {
    return [NSString stringWithFormat:@"%.0f", duration];
}

#pragma mark - 1. BiniLyrics

// Searched by name; answers with candidates (length, word or line timing, and a link to the
// TTML file), and the file is a second request.
static void AskBiniSearch(BHTLyricsQuery* q, BHTLyricsDone done) {
    NSMutableDictionary* query = [@{@"track" : q.title, @"artist" : q.artist} mutableCopy];
    if (q.duration > 0) {
        query[@"duration"] = Seconds(q.duration);
    }
    if (IsString(q.album)) {
        query[@"album"] = q.album;
    }
    Fetch(URLWith(@"https://lyrics-api.binimum.org/", query), nil, ^(NSData* data, NSInteger status, NSError* error) {
        if (Failed(status, error)) {
            done(nil, Failure(status, error), YES);
            return;
        }
        id results = Dig(JSONFrom(data), @"results");
        NSDictionary* best = nil;
        BOOL bestWord = NO;
        double bestGap = 1e9;
        for (NSDictionary* found in [results isKindOfClass:[NSArray class]] ? results : @[]) {
            if (![found isKindOfClass:[NSDictionary class]] || !IsString(found[@"lyricsUrl"])) {
                continue;
            }
            double length = Number(found[@"duration"]);
            // A candidate without a length is kept, but behind any that has a close one.
            double gap = q.duration > 0 ? (length > 0 ? fabs(length - q.duration) : kLengthSlack) : 0;
            if (length > 0 && gap > kLengthSlack) {
                continue;
            }
            BOOL word = [found[@"timing_type"] isEqual:@"word"];
            // Word timing first, then the closest length.
            if (!best || (word && !bestWord) || (word == bestWord && gap < bestGap)) {
                best = found;
                bestWord = word;
                bestGap = gap;
            }
        }
        if (!best) {
            done(nil, @"no match", NO);
            return;
        }
        Fetch([NSURL URLWithString:best[@"lyricsUrl"]], nil, ^(NSData* file, NSInteger fileStatus, NSError* fileError) {
            if (Failed(fileStatus, fileError)) {
                done(nil, [@"file " stringByAppendingString:Failure(fileStatus, fileError)], YES);
                return;
            }
            NSString* ttml = file ? [[NSString alloc] initWithData:file encoding:NSUTF8StringEncoding] : nil;
            NSArray* lines = [BHTLyrics linesFromTTML:ttml];
            done(lines, lines ? nil : @"unreadable TTML", NO);
        });
    });
}

// BiniLyrics' files now live on lrc.red under the recording's ISRC: with Spotify's ISRC that
// is the exact recording, so it is asked first, and the search by name only when it has none.
static void AskBini(BHTLyricsQuery* q, BHTLyricsDone done) {
    if (!IsString(q.isrc)) {
        AskBiniSearch(q, done);
        return;
    }
    NSString* code = [q.isrc stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]];
    NSURL* url = [NSURL URLWithString:[NSString stringWithFormat:@"https://lrc.red/s/%@.ttml", code]];
    Fetch(url, nil, ^(NSData* file, NSInteger status, NSError* error) {
        NSString* ttml = status == 200 && file ? [[NSString alloc] initWithData:file encoding:NSUTF8StringEncoding] : nil;
        NSArray* lines = [BHTLyrics linesFromTTML:ttml];
        if (lines.count) {
            done(lines, nil, NO);
            return;
        }
        AskBiniSearch(q, done);
    });
}

#pragma mark - 2. Musixmatch

static NSString* const kMxmAPI = @"https://apic-appmobile.musixmatch.com/ws/1.1/";
static NSString* const kMxmTokenKey = @"nfb_musixmatch_token";
static NSDate* gMxmRefusedAt; // after a refused token (often a captcha) it is left alone a while

static void MxmCall(NSString* method, NSDictionary<NSString*, NSString*>* params,
                    void (^done)(NSDictionary* message, NSInteger status, NSError* error)) {
    NSMutableDictionary* query = [@{@"format" : @"json", @"app_id" : @"mac-ios-v2.0"} mutableCopy];
    [query addEntriesFromDictionary:params];
    // The token is handed out only to requests that look like Musixmatch's own app.
    NSDictionary* headers = @{
        @"Accept" : @"application/json",
        @"x-mxm-app-version" : @"10.1.1",
        @"X-User-Agent" : @"Musixmatch/2025120901 CFNetwork/3860.300.31 Darwin/25.2.0",
    };
    Fetch(URLWith([kMxmAPI stringByAppendingString:method], query), headers,
          ^(NSData* data, NSInteger status, NSError* error) {
              id message = Dig(JSONFrom(data), @"message");
              done([message isKindOfClass:[NSDictionary class]] ? message : nil, status, error);
          });
}

static void MxmToken(void (^use)(NSString* token, NSString* why)) {
    NSString* kept = [[NSUserDefaults standardUserDefaults] stringForKey:kMxmTokenKey];
    if (kept.length) {
        use(kept, nil);
        return;
    }
    if (gMxmRefusedAt && -[gMxmRefusedAt timeIntervalSinceNow] < 600) {
        use(nil, @"token refused recently");
        return;
    }
    MxmCall(@"token.get", @{}, ^(NSDictionary* message, NSInteger status, NSError* error) {
        id token = Dig(message, @"body/user_token");
        if (IsString(token) && ![token isEqualToString:@"UpgradeRequired"]) {
            [[NSUserDefaults standardUserDefaults] setObject:token forKey:kMxmTokenKey];
            use(token, nil);
        } else {
            gMxmRefusedAt = [NSDate date];
            use(nil, [NSString stringWithFormat:@"token refused (%@)", Dig(message, @"header/hint") ?: Failure(status, error)]);
        }
    });
}

// Word timing: [{"ts": 27.1, "te": 28.2, "x": "line", "l": [{"c": "I've", "o": 0.03}, {"c": " ", "o": 0.4}, ...]}]
// "o" counts from the line's start; a space piece ends the word before it.
static NSArray<BHTLyricLine*>* MxmRichsync(id body) {
    NSMutableArray<BHTLyricLine*>* lines = [NSMutableArray array];
    for (NSDictionary* entry in [body isKindOfClass:[NSArray class]] ? body : @[]) {
        if (![entry isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSTimeInterval start = Number(entry[@"ts"]);
        NSTimeInterval end = Number(entry[@"te"]);
        NSMutableArray<BHTLyricWord*>* words = [NSMutableArray array];
        BOOL afterSpace = YES;
        id pieces = entry[@"l"];
        for (NSDictionary* piece in [pieces isKindOfClass:[NSArray class]] ? pieces : @[]) {
            id text = Dig(piece, @"c");
            if (![text isKindOfClass:[NSString class]]) {
                continue;
            }
            NSTimeInterval at = start + Number(piece[@"o"]);
            BHTLyricWord* last = words.lastObject;
            NSString* trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length == 0) {
                last.end = MAX(at, last.start);
                afterSpace = YES;
                continue;
            }
            if (last && !afterSpace && !Unspaced(trimmed) && !Unspaced(last.text)) {
                last.text = [last.text stringByAppendingString:trimmed]; // "Milion" "," -> one word
                continue;
            }
            if (last && last.end <= last.start) {
                last.end = at;
            }
            BHTLyricWord* word = [BHTLyricWord new];
            word.text = trimmed;
            word.start = at;
            word.end = 0;
            word.joined = last && !afterSpace;
            [words addObject:word];
            afterSpace = NO;
        }
        if (!words.count) {
            continue;
        }
        BHTLyricWord* last = words.lastObject;
        if (last.end <= last.start) {
            last.end = MAX(end, last.start + 0.3);
        }
        BHTLyricLine* line = [BHTLyricLine new];
        line.start = start;
        line.end = MAX(end, last.end);
        line.words = words;
        line.text = IsString(entry[@"x"]) ? entry[@"x"] : LineText(words);
        [lines addObject:line];
    }
    return lines.count ? Sorted(lines) : nil;
}

// Line timing: [{"text": "...", "time": {"total": 3.32}}, ..., {"text": "", ...}]
static NSArray<BHTLyricLine*>* MxmSubtitles(id body) {
    NSMutableArray<BHTLyricLine*>* lines = [NSMutableArray array];
    for (id entry in [body isKindOfClass:[NSArray class]] ? body : @[]) {
        id text = Dig(entry, @"text");
        BHTLyricLine* line = [BHTLyricLine new];
        line.start = Number(Dig(entry, @"time/total"));
        line.text = [text isKindOfClass:[NSString class]] ? text : @"";
        [lines addObject:line];
    }
    return lines.count ? Sorted(lines) : nil;
}

static void MxmAsk(BHTLyricsQuery* q, BOOL mayRenew, BHTLyricsDone done) {
    MxmToken(^(NSString* token, NSString* why) {
        if (!token) {
            done(nil, why, NO);
            return;
        }
        NSDictionary* params = @{
            @"usertoken" : token,
            @"track_spotify_id" : q.trackID,
            @"namespace" : @"lyrics_richsynched",
            @"subtitle_format" : @"mxm",
            @"optional_calls" : @"track.richsync",
            @"richsync_compact_type" : @"words",
        };
        MxmCall(@"macro.subtitles.get", params, ^(NSDictionary* message, NSInteger status, NSError* error) {
            if (!message) {
                done(nil, Failure(status, error), Failed(status, error));
                return;
            }
            NSInteger code = (NSInteger)Number(Dig(message, @"header/status_code"));
            if (code == 401 && mayRenew) {
                // The kept token is no longer taken: forget it and ask for a new one, once.
                [[NSUserDefaults standardUserDefaults] removeObjectForKey:kMxmTokenKey];
                MxmAsk(q, NO, done);
                return;
            }
            id calls = Dig(message, @"body/macro_calls");
            if (code != 200 || ![calls isKindOfClass:[NSDictionary class]]) {
                done(nil, [NSString stringWithFormat:@"status %ld", (long)code], NO);
                return;
            }
            if (Truthy(Dig(calls, @"matcher.track.get/message/body/track/instrumental"))) {
                done(nil, @"instrumental", NO);
                return;
            }
            id rich = Dig(calls, @"track.richsync.get/message/body/richsync");
            if (rich && !Truthy(Dig(rich, @"restricted"))) {
                NSArray* lines = MxmRichsync(JSONFrom(Dig(rich, @"richsync_body")));
                if (lines) {
                    done(lines, nil, NO);
                    return;
                }
            }
            id list = Dig(calls, @"track.subtitles.get/message/body/subtitle_list");
            id subtitle = [list isKindOfClass:[NSArray class]] && [list count] ? Dig([list firstObject], @"subtitle") : nil;
            if (subtitle && !Truthy(Dig(subtitle, @"restricted"))) {
                NSArray* lines = MxmSubtitles(JSONFrom(Dig(subtitle, @"subtitle_body")));
                if (lines) {
                    done(lines, nil, NO);
                    return;
                }
            }
            done(nil, @"no timed lyrics", NO);
        });
    });
}

static void AskMusixmatch(BHTLyricsQuery* q, BHTLyricsDone done) {
    if (!IsString(q.trackID)) {
        done(nil, @"no track id", NO);
        return;
    }
    MxmAsk(q, YES, done);
}

#pragma mark - 3. Unison

static void AskUnison(BHTLyricsQuery* q, BHTLyricsDone done) {
    NSMutableDictionary* query = [@{@"song" : q.title, @"artist" : q.artist} mutableCopy];
    if (q.duration > 0) {
        query[@"duration"] = Seconds(q.duration);
    }
    if (IsString(q.album)) {
        query[@"album"] = q.album;
    }
    Fetch(URLWith(@"https://unison.boidu.dev/lyrics", query), nil, ^(NSData* body, NSInteger status, NSError* error) {
        if (Failed(status, error)) {
            done(nil, Failure(status, error), YES);
            return;
        }
        id data = Dig(JSONFrom(body), @"data");
        if (![data isKindOfClass:[NSDictionary class]]) {
            done(nil, @"no match", NO);
            return;
        }
        double length = Number(data[@"duration"]);
        if (q.duration > 0 && length > 0 && fabs(length - q.duration) > kLengthSlack) {
            done(nil, [NSString stringWithFormat:@"other cut (%.0fs off)", fabs(length - q.duration)], NO);
            return;
        }
        NSArray* lines = nil;
        if ([data[@"format"] isEqual:@"ttml"]) {
            lines = [BHTLyrics linesFromTTML:data[@"lyrics"]];
        } else if ([data[@"format"] isEqual:@"lrc"] && IsString(data[@"lyrics"])) {
            lines = [BHTLyrics linesFromLRC:data[@"lyrics"]];
        }
        done(lines.count ? lines : nil, lines.count ? nil : [NSString stringWithFormat:@"format %@", data[@"format"]], NO);
    });
}

#pragma mark - 4. LRCLIB

static id Synced(id record) {
    return [record isKindOfClass:[NSDictionary class]] && IsString(record[@"syncedLyrics"]) ? record[@"syncedLyrics"]
                                                                                           : nil;
}

// Spotify titles carry edition notes LRCLIB often lacks ("Song - Remastered 2011",
// "Song (feat. Someone)"). Used only for the looser search.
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

static void AskLRCLIB(BHTLyricsQuery* q, BHTLyricsDone done) {
    NSDictionary* exact = @{
        @"track_name" : q.title,
        @"artist_name" : q.artist,
        @"album_name" : q.album ?: @"",
        @"duration" : Seconds(q.duration),
    };
    Fetch(URLWith(@"https://lrclib.net/api/get", exact), nil, ^(NSData* data, NSInteger status, NSError* error) {
        id record = status == 200 ? JSONFrom(data) : nil;
        if (Synced(record)) {
            done([BHTLyrics linesFromLRC:Synced(record)], nil, NO);
            return;
        }
        if (Truthy(Dig(record, @"instrumental"))) {
            done(nil, @"instrumental", NO);
            return;
        }
        NSDictionary* loose = @{@"track_name" : PlainTitle(q.title), @"artist_name" : q.artist};
        Fetch(URLWith(@"https://lrclib.net/api/search", loose), nil, ^(NSData* found, NSInteger searchStatus, NSError* searchError) {
            if (Failed(searchStatus, searchError)) {
                done(nil, Failure(searchStatus, searchError), YES);
                return;
            }
            id results = JSONFrom(found);
            NSString* best = nil;
            double bestGap = 1e9;
            for (id candidate in [results isKindOfClass:[NSArray class]] ? results : @[]) {
                if (!Synced(candidate)) {
                    continue;
                }
                double gap = q.duration > 0 ? fabs(Number(candidate[@"duration"]) - q.duration) : 0;
                if (gap < bestGap) {
                    bestGap = gap;
                    best = Synced(candidate);
                }
            }
            if (best && bestGap <= kLengthSlack) {
                done([BHTLyrics linesFromLRC:best], nil, NO);
            } else {
                done(nil, best ? [NSString stringWithFormat:@"other cut (%.0fs off)", bestGap] : @"no match", NO);
            }
        });
    });
}

#pragma mark - In turn

static NSArray<NSString*>* SourceNames(void) {
    return @[ @"BiniLyrics", @"Musixmatch", @"Unison", @"LRCLIB" ];
}

static void AskSource(NSUInteger i, BHTLyricsQuery* q, BHTLyricsDone done) {
    switch (i) {
        case 0: AskBini(q, done); break;
        case 1: AskMusixmatch(q, done); break;
        case 2: AskUnison(q, done); break;
        default: AskLRCLIB(q, done); break;
    }
}

static NSMutableDictionary<NSString*, NSDictionary*>* LyricsCache(void) {
    static NSMutableDictionary<NSString*, NSDictionary*>* cache;
    if (!cache) {
        cache = [NSMutableDictionary dictionary];
    }
    return cache;
}

// Asks source i, and the next one when it has nothing.
static void AskFrom(NSUInteger i, BHTLyricsQuery* q, NSString* key, NSMutableArray<NSString*>* tried,
                    BOOL anyAnswered, void (^completion)(NSArray<BHTLyricLine*>*, NSString*)) {
    NSArray<NSString*>* names = SourceNames();
    if (i >= names.count) {
        NSString* note = [@"none: " stringByAppendingString:[tried componentsJoinedByString:@", "]];
        if (anyAnswered) {
            LyricsCache()[key] = @{@"note" : note};
        }
        completion(nil, note);
        return;
    }
    AskSource(i, q, ^(NSArray<BHTLyricLine*>* lines, NSString* detail, BOOL networkFailed) {
        if (lines.count) {
            NSString* earlier = tried.count ? [NSString stringWithFormat:@" (%@)", [tried componentsJoinedByString:@", "]] : @"";
            NSString* note = [NSString stringWithFormat:@"%@ %@, %lu lines%@", names[i], HasWords(lines) ? @"word" : @"line",
                                                        (unsigned long)lines.count, earlier];
            LyricsCache()[key] = @{@"lines" : lines, @"note" : note};
            completion(lines, note);
            return;
        }
        [tried addObject:[NSString stringWithFormat:@"%@ %@", names[i], detail ?: @"empty"]];
        AskFrom(i + 1, q, key, tried, anyAnswered || !networkFailed, completion);
    });
}

@implementation BHTLyrics

+ (NSArray<BHTLyricLine*>*)linesFromLRC:(NSString*)lrc {
    NSMutableArray<BHTLyricLine*>* lines = [NSMutableArray array];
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
        // A line sung more than once can carry several stamps: "[00:12.00][01:40.00]words".
        NSMutableArray<NSNumber*>* at = [NSMutableArray array];
        NSTextCheckingResult* match;
        while ((match = [stamp firstMatchInString:line options:0 range:NSMakeRange(0, line.length)])) {
            double minutes = [[line substringWithRange:[match rangeAtIndex:1]] doubleValue];
            NSString* seconds = [[line substringWithRange:[match rangeAtIndex:2]] stringByReplacingOccurrencesOfString:@":"
                                                                                                         withString:@"."];
            [at addObject:@(minutes * 60 + seconds.doubleValue)];
            line = [line substringFromIndex:NSMaxRange(match.range)];
        }
        NSString* words = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        for (NSNumber* time in at) {
            BHTLyricLine* entry = [BHTLyricLine new];
            entry.start = MAX(0, time.doubleValue - offset);
            entry.text = words;
            [lines addObject:entry];
        }
    }
    return Sorted(lines);
}

+ (NSArray<BHTLyricLine*>*)linesFromTTML:(NSString*)ttml {
    if (!IsString(ttml)) {
        return nil;
    }
    NSXMLParser* parser = [[NSXMLParser alloc] initWithData:[ttml dataUsingEncoding:NSUTF8StringEncoding]];
    BHTTTMLReader* reader = [BHTTTMLReader new];
    reader.lines = [NSMutableArray array];
    parser.delegate = reader;
    [parser parse];
    return reader.lines.count ? Sorted(reader.lines) : nil;
}

+ (void)fetchForTrackID:(NSString*)trackID
                   isrc:(NSString*)isrc
                  title:(NSString*)title
                 artist:(NSString*)artist
                  album:(NSString*)album
               duration:(NSTimeInterval)duration
             completion:(void (^)(NSArray<BHTLyricLine*>* lines, NSString* note))completion {
    NSString* key = [NSString stringWithFormat:@"%@|%@|%@", trackID ?: @"", title ?: @"", artist ?: @""];
    NSDictionary* kept = LyricsCache()[key];
    if (kept) {
        completion(kept[@"lines"], kept[@"note"]);
        return;
    }
    if (!IsString(title) || !IsString(artist)) {
        completion(nil, @"none: no title");
        return;
    }
    BHTLyricsQuery* q = [BHTLyricsQuery new];
    q.trackID = trackID;
    q.isrc = isrc;
    q.title = title;
    q.artist = artist;
    q.album = album;
    q.duration = duration;
    AskFrom(0, q, key, [NSMutableArray array], NO, completion);
}

@end
