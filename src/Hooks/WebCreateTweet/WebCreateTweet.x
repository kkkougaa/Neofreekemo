#import "WebCreateTweet.h"
#import "WebCreateTweetInternal.h"
#import "../HookHelpers.h"
#import "DeferredResume.h"

%hook T1WebViewController
- (id)initWithRootURL:(NSURL*)rootURL
                      account:(id)account
           shouldAuthenticate:(BOOL)shouldAuthenticate
    shouldPresentAsNativePage:(BOOL)shouldPresentAsNativePage
                 sourceStatus:(id)sourceStatus
              scribeComponent:(id)scribeComponent
             scribeParameters:(id)scribeParameters {
    NSDictionary* session = shouldAuthenticate ? BHTCachedWebSessionForAccount(account) : nil;
    if (!session) {
        return %orig;
    }

    self = %orig(rootURL, account, NO, shouldPresentAsNativePage, sourceStatus, scribeComponent,
                     scribeParameters);
    if (self) {
        BHTRememberWebViewSession(self, session);
    }
    return self;
}

// Every web view goes through here, store web cookies so that we don't have a miss
- (void)_t1_sharedInitWithRootURL:(id)rootURL
                          account:(id)account
                     sourceStatus:(id)sourceStatus
                  scribeComponent:(id)scribeComponent
                 scribeParameters:(id)scribeParameters {
    %orig;
    BHTCaptureWebViewSession(self, account);
}

// Called from -loadView with the configuration the webview is about to be created with.
- (id)updateConfiguration:(id)configuration {
    id result = %orig;
    BHTSeedCookieLoginConfiguration(self, configuration, result);
    return result;
}

%end

%hook _TtC14T1TwitterSwift26PreloadedWebviewController
- (id)updateConfiguration:(id)configuration {
    id result = %orig;
    BHTSeedCookieLoginConfiguration(self, configuration, result);
    return result;
}
%end

%hook WKWebView
- (WKNavigation*)loadRequest:(NSURLRequest*)request {
    NSURLRequest* effective = BHTPrepareCookieLoginLoad(self, request);
    return effective ? %orig(effective) : nil;
}
%end

// 7.3.211 (the user: sending shows an error once, yet the tweet goes up). Each
// tweet-sending answer is noted for the shake dump: when, which operation and
// host, the HTTP status, whether a tweet ID came back, and the server's error
// messages (never the tweet's text).
//
// 7.3.212: the 7.3.211 dump showed it. A send got 200 with a tweet ID, X still
// took it as failed, sent the same tweet again 3 s later, and that second try
// got "Status is a duplicate" (187), which X showed as the error. So a 187
// answer that comes within a minute of a successful send of the same text by the
// same account is swapped for that successful answer: X then sees the tweet it
// already posted, and no error. Nothing is posted twice: the server refused the
// second try anyway.
static NSMutableArray<NSString*>* gSendLog;
static NSMutableDictionary<NSString*, NSDictionary*>* gLastSuccess; // user ID -> {date, data, text, id}
static NSUInteger gRescued;

static void AddSendLine(NSString* line) {
    NSString* stamped = [NSString stringWithFormat:@"%@ %@",
                                                   [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                                                  dateStyle:NSDateFormatterNoStyle
                                                                                  timeStyle:NSDateFormatterMediumStyle],
                                                   line];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gSendLog) gSendLog = [NSMutableArray array];
        [gSendLog addObject:stamped];
        while (gSendLog.count > 14) [gSendLog removeObjectAtIndex:0];
    });
}

static BOOL IsSendOperation(NSURLRequest* request) {
    NSString* operation = request.URL.lastPathComponent ?: @"";
    return [operation isEqualToString:@"CreateTweet"] || [operation isEqualToString:@"CreateNoteTweet"];
}

// The account the web request posts as: its twid cookie.
static NSString* SendUserID(NSURLRequest* request) {
    NSString* cookie = [request valueForHTTPHeaderField:@"Cookie"];
    NSRange r = cookie ? [cookie rangeOfString:@"twid=u%3D"] : NSMakeRange(NSNotFound, 0);
    if (r.location == NSNotFound) return nil;
    NSString* rest = [cookie substringFromIndex:NSMaxRange(r)];
    NSUInteger n = 0;
    while (n < rest.length && [rest characterAtIndex:n] >= '0' && [rest characterAtIndex:n] <= '9') n++;
    return n ? [rest substringToIndex:n] : nil;
}

// The tweet's text and what it answers, to tell a retry from a new tweet. Kept
// in memory only; the dump shows only its length and a short hash.
static NSString* SendTextKey(NSURLRequest* request) {
    NSData* body = request.HTTPBody;
    if (!body.length) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
    id variables = [json isKindOfClass:[NSDictionary class]] ? json[@"variables"] : nil;
    if ([variables isKindOfClass:[NSString class]])
        variables = [NSJSONSerialization JSONObjectWithData:[variables dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![variables isKindOfClass:[NSDictionary class]]) return nil;
    id text = variables[@"tweet_text"];
    if (![text isKindOfClass:[NSString class]]) return nil;
    id reply = variables[@"reply"];
    id replyTo = [reply isKindOfClass:[NSDictionary class]] ? reply[@"in_reply_to_tweet_id"] : nil;
    return [NSString stringWithFormat:@"%@|%@", replyTo ?: @"", text];
}

static NSString* ShortKey(NSString* key) {
    if (!key) return @"?";
    return [NSString stringWithFormat:@"%lu/%04lx", (unsigned long)key.length, (unsigned long)(key.hash & 0xffff)];
}

static NSData* HandleSendResponse(NSURLRequest* request, NSURLResponse* response, NSData* data) {
    if (!IsSendOperation(request)) return data;
    NSString* operation = request.URL.lastPathComponent;
    NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse*)response statusCode] : 0;
    NSString* tweetID = nil;
    NSString* typeName = nil;
    BOOL duplicate = NO;
    NSMutableArray<NSString*>* errors = [NSMutableArray array];
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([json isKindOfClass:[NSDictionary class]]) {
        NSDictionary* payload = json[@"data"];
        if ([payload isKindOfClass:[NSDictionary class]]) {
            for (id value in payload.allValues) {
                if (![value isKindOfClass:[NSDictionary class]]) continue;
                id result = ((NSDictionary*)value)[@"tweet_results"];
                result = [result isKindOfClass:[NSDictionary class]] ? result[@"result"] : nil;
                if (![result isKindOfClass:[NSDictionary class]]) continue;
                id type = result[@"__typename"];
                typeName = [type isKindOfClass:[NSString class]] ? type : @"(none)";
                id rest = result[@"rest_id"] ?: ([result[@"tweet"] isKindOfClass:[NSDictionary class]] ? result[@"tweet"][@"rest_id"] : nil);
                if ([rest isKindOfClass:[NSString class]]) tweetID = rest;
            }
        }
        id list = json[@"errors"];
        if ([list isKindOfClass:[NSArray class]]) {
            for (id error in list) {
                if (![error isKindOfClass:[NSDictionary class]]) continue;
                NSString* message = [error[@"message"] isKindOfClass:[NSString class]] ? error[@"message"] : @"?";
                if (message.length > 120) message = [message substringToIndex:120];
                if ([error[@"code"] respondsToSelector:@selector(integerValue)] && [error[@"code"] integerValue] == 187) duplicate = YES;
                if (errors.count < 3) [errors addObject:[NSString stringWithFormat:@"%@ (code %@)", message, error[@"code"] ?: @"-"]];
            }
        }
    }

    NSString* user = SendUserID(request);
    NSString* textKey = SendTextKey(request);
    NSData* answer = data;
    NSString* note = @"";
    static NSObject* lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    @synchronized(lock) {
        if (!gLastSuccess) gLastSuccess = [NSMutableDictionary dictionary];
        if (tweetID && code == 200 && user) {
            gLastSuccess[user] = @{@"date" : [NSDate date], @"data" : data, @"text" : textKey ?: @"", @"id" : tweetID};
        } else if (duplicate && !tweetID && user) {
            NSDictionary* last = gLastSuccess[user];
            NSTimeInterval age = last ? -[last[@"date"] timeIntervalSinceNow] : 1e9;
            BOOL sameText = !textKey || [last[@"text"] length] == 0 || [last[@"text"] isEqualToString:textKey];
            if (last && age < 60 && sameText) {
                answer = last[@"data"];
                gRescued++;
                note = [NSString stringWithFormat:@" -> answered with the earlier success (tweet %@, %.0fs ago)", last[@"id"], age];
            } else {
                note = [NSString stringWithFormat:@" -> left as is (%@)", !last ? @"no earlier success" : age >= 60 ? @"earlier success too old" : @"different text"];
            }
        }
    }

    AddSendLine([NSString stringWithFormat:@"answer %@ %@ status=%ld (%@) tweet=%@ type=%@ text=%@ errors=%@%@",
                                           operation, request.URL.host ?: @"-", (long)code,
                                           [request.URL.path hasPrefix:@"/i/api/"] ? BHTPostTokenNote() : @"native", tweetID ?: @"-",
                                           typeName ?: @"-", ShortKey(textKey),
                                           errors.count ? [errors componentsJoinedByString:@" | "] : @"none", note]);
    return answer;
}

static void NoteSendAsked(NSURLRequest* original, NSURLRequest* outgoing, BOOL deferred) {
    if (!IsSendOperation(original)) return;
    AddSendLine([NSString stringWithFormat:@"asked %@ text=%@ %@", original.URL.lastPathComponent, ShortKey(SendTextKey(original)),
                                           outgoing ? @"(web)" : deferred ? @"(web, waiting for credentials)" : @"(left native)"]);
}

NSString* NFBTweetSendDebugText(void) {
    NSString* body = gSendLog.count ? [gSendLog componentsJoinedByString:@"\n"] : @"(no tweet sent since launch)";
    return [NSString stringWithFormat:@"duplicate answers swapped for the earlier success: %lu\n%@", (unsigned long)gRescued, body];
}

// Adapt web mutation responses before TNL hands them to the native GraphQL decoder.
%hook TNLResponseInfo

- (instancetype)initWithFinalURLRequest:(NSURLRequest*)request
                            URLResponse:(NSURLResponse*)response
                                 source:(NSInteger)source
                                   data:(NSData*)data
                     temporarySavedFile:(id)temporarySavedFile {
    NSData* answer = data;
    @try {
        answer = HandleSendResponse(request, response, data) ?: data;
    } @catch (__unused NSException* exception) {
        answer = data;
    }
    return %orig(request, response, source, answer, temporarySavedFile);
}

%end

%hook NSURLSessionTask
- (void)resume {
    BHTPrepareWebTaskForResume(self);
    if (!BHTHandleDeferredResume(self, ^{ %orig; })) {
        %orig;
    }
}

- (void)suspend {
    if (!BHTHandleDeferredSuspend(self)) {
        %orig;
    }
}
%end

%hook NSURLSession

- (NSURLSessionDataTask*)dataTaskWithRequest:(NSURLRequest*)request {
    BOOL shouldWait = NO;
    NSMutableURLRequest* outgoing = BHTWebRequestFromNativeSend(request, &shouldWait);
    NSURLSessionDataTask* task = %orig(outgoing ?: request);
    if (shouldWait) {
        BHTDeferWebRewrite(task, request);
    }
    @try {
        NoteSendAsked(request, outgoing, shouldWait);
    } @catch (__unused NSException* exception) {
    }
    BHTWatchCreateTweetTask(task, outgoing);
    return task;
}

- (NSURLSessionDataTask*)dataTaskWithRequest:(NSURLRequest*)request
                           completionHandler:(id)completionHandler {
    BOOL shouldWait = NO;
    NSMutableURLRequest* outgoing = BHTWebRequestFromNativeSend(request, &shouldWait);
    NSURLSessionDataTask* task = %orig(outgoing ?: request, completionHandler);
    if (shouldWait) {
        BHTDeferWebRewrite(task, request);
    }
    @try {
        NoteSendAsked(request, outgoing, shouldWait);
    } @catch (__unused NSException* exception) {
    }
    BHTWatchCreateTweetTask(task, outgoing);
    return task;
}

- (NSURLSessionDataTask*)dataTaskWithRequest:(NSURLRequest*)request
                                    delegate:(id)delegate {
    BOOL shouldWait = NO;
    NSMutableURLRequest* outgoing = BHTWebRequestFromNativeSend(request, &shouldWait);
    NSURLSessionDataTask* task = %orig(outgoing ?: request, delegate);
    if (shouldWait) {
        BHTDeferWebRewrite(task, request);
    }
    @try {
        NoteSendAsked(request, outgoing, shouldWait);
    } @catch (__unused NSException* exception) {
    }
    BHTWatchCreateTweetTask(task, outgoing);
    return task;
}

- (NSURLSessionDataTask*)dataTaskWithRequest:(NSURLRequest*)request
                                    delegate:(id)delegate
                               delegateQueue:(NSOperationQueue*)delegateQueue {
    BOOL shouldWait = NO;
    NSMutableURLRequest* outgoing = BHTWebRequestFromNativeSend(request, &shouldWait);
    NSURLSessionDataTask* task = %orig(outgoing ?: request, delegate, delegateQueue);
    if (shouldWait) {
        BHTDeferWebRewrite(task, request);
    }
    @try {
        NoteSendAsked(request, outgoing, shouldWait);
    } @catch (__unused NSException* exception) {
    }
    BHTWatchCreateTweetTask(task, outgoing);
    return task;
}

- (NSURLSessionUploadTask*)uploadTaskWithRequest:(NSURLRequest*)request fromData:(NSData*)bodyData {
    BOOL shouldWait = NO;
    NSMutableURLRequest* outgoing = BHTWebRequestFromNativeSend(request, &shouldWait);
    NSURLSessionUploadTask* task = %orig(outgoing ?: request, bodyData);
    if (shouldWait) {
        BHTDeferWebRewrite(task, request);
    }
    @try {
        NoteSendAsked(request, outgoing, shouldWait);
    } @catch (__unused NSException* exception) {
    }
    BHTWatchCreateTweetTask(task, outgoing);
    return task;
}

- (NSURLSessionUploadTask*)uploadTaskWithRequest:(NSURLRequest*)request fromFile:(NSURL*)fileURL {
    BOOL shouldWait = NO;
    NSMutableURLRequest* outgoing = BHTWebRequestFromNativeSend(request, &shouldWait);
    NSURLSessionUploadTask* task = %orig(outgoing ?: request, fileURL);
    if (shouldWait) {
        BHTDeferWebRewrite(task, request);
    }
    @try {
        NoteSendAsked(request, outgoing, shouldWait);
    } @catch (__unused NSException* exception) {
    }
    BHTWatchCreateTweetTask(task, outgoing);
    return task;
}

- (NSURLSessionUploadTask*)uploadTaskWithStreamedRequest:(NSURLRequest*)request {
    BOOL shouldWait = NO;
    NSMutableURLRequest* outgoing = BHTWebRequestFromNativeSend(request, &shouldWait);
    NSURLSessionUploadTask* task = %orig(outgoing ?: request);
    if (shouldWait) {
        BHTDeferWebRewrite(task, request);
    }
    @try {
        NoteSendAsked(request, outgoing, shouldWait);
    } @catch (__unused NSException* exception) {
    }
    BHTWatchCreateTweetTask(task, outgoing);
    return task;
}

%end
