#import "WebCreateTweet.h"
#import "../HookHelpers.h"
#import "DeferredResume.h"
#import "TweetResponse.h"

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
static NSMutableArray<NSString*>* gSendLog;

static void NoteSendResponse(NSURLRequest* request, NSURLResponse* response, NSData* data) {
    NSString* operation = request.URL.lastPathComponent ?: @"";
    if (![operation isEqualToString:@"CreateTweet"] && ![operation isEqualToString:@"CreateNoteTweet"]) return;
    NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse*)response statusCode] : 0;
    NSString* tweetID = @"-";
    NSMutableArray<NSString*>* errors = [NSMutableArray array];
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([json isKindOfClass:[NSDictionary class]]) {
        NSDictionary* payload = json[@"data"];
        if ([payload isKindOfClass:[NSDictionary class]]) {
            for (id value in payload.allValues) {
                if (![value isKindOfClass:[NSDictionary class]]) continue;
                id result = ((NSDictionary*)value)[@"tweet_results"];
                result = [result isKindOfClass:[NSDictionary class]] ? result[@"result"] : nil;
                id rest = [result isKindOfClass:[NSDictionary class]] ? (result[@"rest_id"] ?: ([result[@"tweet"] isKindOfClass:[NSDictionary class]] ? result[@"tweet"][@"rest_id"] : nil)) : nil;
                if ([rest isKindOfClass:[NSString class]]) tweetID = rest;
                else if (result) tweetID = [NSString stringWithFormat:@"(result without id: %@)", [result isKindOfClass:[NSDictionary class]] ? result[@"__typename"] : NSStringFromClass([result class])];
            }
        }
        id list = json[@"errors"];
        if ([list isKindOfClass:[NSArray class]]) {
            for (id error in list) {
                if (![error isKindOfClass:[NSDictionary class]]) continue;
                NSString* message = [error[@"message"] isKindOfClass:[NSString class]] ? error[@"message"] : @"?";
                if (message.length > 120) message = [message substringToIndex:120];
                [errors addObject:[NSString stringWithFormat:@"%@ (code %@)", message, error[@"code"] ?: @"-"]];
                if (errors.count >= 3) break;
            }
        }
    } else if (data.length) {
        tweetID = [NSString stringWithFormat:@"(not JSON, %lu B)", (unsigned long)data.length];
    }
    NSString* line = [NSString stringWithFormat:@"%@ %@ %@ status=%ld tweet=%@ errors=%@",
                                                [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                                               dateStyle:NSDateFormatterNoStyle
                                                                               timeStyle:NSDateFormatterMediumStyle],
                                                operation, request.URL.host ?: @"-", (long)code, tweetID,
                                                errors.count ? [errors componentsJoinedByString:@" | "] : @"none"];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gSendLog) gSendLog = [NSMutableArray array];
        [gSendLog addObject:line];
        while (gSendLog.count > 10) [gSendLog removeObjectAtIndex:0];
    });
}

NSString* NFBTweetSendDebugText(void) {
    return gSendLog.count ? [gSendLog componentsJoinedByString:@"\n"] : @"(no tweet sent since launch)";
}

// Adapt web mutation responses before TNL hands them to the native GraphQL decoder.
%hook TNLResponseInfo

- (instancetype)initWithFinalURLRequest:(NSURLRequest*)request
                            URLResponse:(NSURLResponse*)response
                                 source:(NSInteger)source
                                   data:(NSData*)data
                     temporarySavedFile:(id)temporarySavedFile {
    @try {
        NoteSendResponse(request, response, data);
    } @catch (__unused NSException* exception) {
    }
    return %orig(request, response, source, BHTAdaptWebTweetResponse(data, request.URL), temporarySavedFile);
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
    BHTWatchCreateTweetTask(task, outgoing);
    return task;
}

%end
