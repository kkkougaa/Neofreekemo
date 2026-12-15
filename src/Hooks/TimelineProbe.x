//
//  TimelineProbe.x
//  NeoFreeBird
//
//  With the shake dump on, keeps a short list of the app's recent GraphQL
//  timeline requests for the debug dump (TIMELINE REQUESTS): time, method,
//  operation, status, size and an account tag, so a dump shows whether A's
//  and B's timelines were asked for. Nothing that identifies the user or
//  carries a credential is kept.
//
//  7.3.217: the investigation parts of the unified-timeline groundwork are
//  gone (the JSON outline of each response, the query parameter listing and
//  UnifiedTimelineProbe.x, whose start was no longer called from anywhere).
//

#import "HookHelpers.h"
#import <CommonCrypto/CommonDigest.h>

static NSMutableArray<NSString*>* gProbeLog;
static const NSUInteger kProbeLogLimit = 30;

static BOOL IsTimelineOperation(NSString* operation) {
    return [operation rangeOfString:@"Timeline" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

// Which credential a request carried, without keeping it: the first 4 hex digits of a
// SHA-256 of the Authorization and Cookie headers. Equal tags = same account.
static NSString* AuthTag(NSURLRequest* request) {
    NSString* auth = [NSString stringWithFormat:@"%@|%@", [request valueForHTTPHeaderField:@"Authorization"] ?: @"",
                                                [request valueForHTTPHeaderField:@"Cookie"] ?: @""];
    NSData* data = [auth dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [NSString stringWithFormat:@"%02x%02x", digest[0], digest[1]];
}

static void RecordTimelineResponse(NSURLRequest* request, NSURLResponse* response, NSData* data) {
    NSArray* parts = request.URL.path.pathComponents;
    NSUInteger graphql = [parts indexOfObject:@"graphql"];
    if (graphql == NSNotFound || graphql + 2 >= parts.count) {
        return;
    }
    NSString* operation = parts.lastObject;
    if (!IsTimelineOperation(operation)) {
        return;
    }
    NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse*)response).statusCode : -1;
    static NSDateFormatter* formatter;
    @synchronized([NSObject class]) {
        if (!gProbeLog) {
            gProbeLog = [NSMutableArray array];
            formatter = [NSDateFormatter new];
            formatter.dateFormat = @"HH:mm:ss";
        }
        [gProbeLog addObject:[NSString stringWithFormat:@"%@ %@ %@ %ld %lu B auth#%@", [formatter stringFromDate:[NSDate date]],
                                                        request.HTTPMethod ?: @"GET", operation, (long)status,
                                                        (unsigned long)data.length, AuthTag(request)]];
        while (gProbeLog.count > kProbeLogLimit) [gProbeLog removeObjectAtIndex:0];
    }
}

NSString* NFBTimelineProbeText(void) {
    @synchronized([NSObject class]) {
        if (gProbeLog.count == 0) {
            return @"(no timeline requests recorded; scroll or refresh Home first)";
        }
        return [gProbeLog componentsJoinedByString:@"\n"];
    }
}

%hook TNLResponseInfo

- (instancetype)initWithFinalURLRequest:(NSURLRequest*)request
                            URLResponse:(NSURLResponse*)response
                                 source:(NSInteger)source
                                   data:(NSData*)data
                     temporarySavedFile:(id)temporarySavedFile {
    if ([BHTSettings boolForKey:@"kemo_shake_dump"] && request.URL) {
        @try {
            RecordTimelineResponse(request, response, data);
        } @catch (__unused NSException* exception) {
        }
    }
    return %orig;
}

%end
