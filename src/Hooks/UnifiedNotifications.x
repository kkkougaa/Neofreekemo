//
//  UnifiedNotifications.x
//  NeoFreeBird
//
//  Step 0 of mixing B's notifications into A's notifications tab (A/B unified
//  mode): nothing is merged or shown yet. When A's notifications tab appears,
//  B's notifications screen is built off screen with X's own
//  -[T1NotificationsViewController initWithAccount:interactionsTimelineBridge:]
//  and -[T1URTNotificationsInteractionsTimelineBridge initWithAccount:], both
//  for B's account, so B's notifications load as B the way X loads them. The
//  sections its inner T1URTViewController receives are summarised for the dump
//  (item classes, and for the first items of each class the getters that look
//  useful), next to the same summary of A's on-screen list, to plan the merge.
//  At most once every 10 minutes; torn down after 20s or two section updates.
//  Read only: nothing here sends an action.
//
//  7.3.151, step 2 (the separated variant): A's list is never touched. B's rows
//  are NOT mixed into it: X keeps its own bookkeeping for the list (entries,
//  last-seen cursor, viewed cells) in Swift code the dump does not show, so
//  rows of another account in it could not be proven harmless to A's marks.
//  Instead an "A | B" switch (the two account pictures, a glass highlight
//  behind the one in use) sits at the notifications tab's avatar button while
//  unified is active: X's avatar is A's side, B's picture is a bar button item
//  of ours right after it, and a tap on either toggles the list (X's own tap
//  on that one button is replaced; other tabs' buttons are never touched).
//  Where that cannot be done the same control takes the title's place, or the
//  top of the list; all of it is taken off when unified is not active
//  (kemo_unified_notif_filter, "a" unless picked). On B, X's own notifications
//  screen for B (the same two inits as step 0, with B's account) is added as a
//  child of A's notifications screen and covers A's list. Everything in it is
//  X's own code holding B's account; on top of that:
//  - a tweet opened from it gets B's account if X passed A's
//    (T1ConversationContainerViewController inits),
//  - like / repost / reply buttons in it are stopped here until
//    UnifiedTimeline.x says it sends them as B (NFBUnifiedNotificationsReactionsWired),
//  - it takes no touch once the pair, the mode or the switch no longer says B.
//  Looking at it counts as B having checked notifications: X's own B screen is
//  really on screen, so X marks them seen the way it does for B's own tab, and
//  the dock's B number is hidden locally (NFBUnifiedNotificationsBadgeOverride)
//  until X's list gives a different one. The off-screen read of step 0 stays
//  silent and is skipped while B's screen is shown.
//  Also 7.3.151: everything here is inert unless unified mode is active (found
//  inactive, B's screens, the switch and what was learnt are dropped at once);
//  lists are summarised only when the dump is asked for; the off-screen
//  screen's "rows were viewed" calls (-[T1URTViewController
//  markAsViewedHelper:didViewCells:], -[TFNMarkAsViewedHelper _markAsViewed])
//  are dropped for that instance, so the silent read does not start X's
//  seen-marking; the 10-minute limit is kept across relaunches, and the user's
//  pull-to-refresh on A's list (-[T1URTViewController loadTop:] while the list
//  is being dragged) reads B again after 30s.
//

#import "HookHelpers.h"
#import "../Core/NFBHaptics.h"
#import <malloc/malloc.h>

extern void NFBShowNotice(NSString* text);
extern UIColor* NFBUnifiedBColor(void);
extern UIFont* NFBXFont(CGFloat size, UIFontWeight weight);
extern void NFBUnifiedGuardNote(NSSet<NSNumber*>* ids, id bAccount);
extern NSInteger NFBTabNotificationCount(UIWindow* window);  // HeaderBubble.x: the tab bar's notifications number, -1 unknown

NSInteger NFBUnifiedNotificationsBadgeOverride(id account);
static void UNUpdateBadgesSoon(void);

static NSString* const kNotifFilterKey = @"kemo_unified_notif_filter";  // "a" (or unset) / "b"
static NSString* const kNotifSeenKey = @"kemo_unified_notif_b_seen";    // {id, base}: B seen here, dock number then
static NSString* const kDockCountsKey = @"kemo_account_unread_counts";  // AccountBubbles.x's saved numbers
static const NSInteger kFilterTag = 0x4E4646;                           // "NFF"

static UIViewController* gBLive;  // B's notifications screen shown on screen (switch on B)
static UIView* gBLiveHost;
static __weak UIViewController* gBLiveParent;
static NSString* gBLiveOwner;
static NSString* gBLiveTop;
static NSUInteger gBLiveUpdates;
static NSArray* gBLiveSections;
static NSString* gBLiveListClass;
static NSString* const kNotifLastReadKey = @"kemo_unified_notif_last_read";  // when B was last read off screen
static NSUInteger gSilentViewedStopped;
static NSMutableSet<NSNumber*>* gBNotifStatusIDs;
static NSString* gNotifPairKey;
static NSString* gBSeenSignature;
static NSUInteger gBSeenBatches;
static BOOL gAVisible;
static BOOL gReactionsWired;
static NSUInteger gReactionsBlocked;
static NSUInteger gOpenedAsB;
static NSString* gFilterPlace = @"not installed";
static NSUInteger gTabRetapToggles;
static NSString* gTabRetapNote = @"never called";
static NSString* gTabRetapSeen = @"-";
static NSUInteger gTabXNavCalls;
static NSUInteger gTabLongPressSkips;
static NSString* gTabRetapClass = @"-";
static BOOL gTabRetapInside;
static __weak UIView* gFilterView;

static const NSTimeInterval kNotifEvery = 10 * 60;
static const NSTimeInterval kNotifLife = 20;

static UIViewController* gBNotifController;
static UIView* gBNotifHost;
static NSUInteger gBNotifArrivals;
static CFAbsoluteTime gBNotifLast;
// 7.3.151: the lists' last sections are kept and only summarised when the dump
// is asked for (it was on every update, calling getters on X's view models).
static NSArray* gBNotifSections;
static NSString* gBNotifListClass;
static NSArray* gANotifSections;
static NSString* gANotifListClass;
static __weak UIViewController* gANotifController;
static NSMutableArray<NSString*>* gNotifLog;

// 7.3.151: this file's own lock (it was [NSObject class], shared with other files).
static NSObject* UNLock(void) {
    static NSObject* lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [NSObject new];
    });
    return lock;
}

static void UNLog(NSString* line) {
    NSDateFormatter* formatter = [NSDateFormatter new];
    formatter.dateFormat = @"HH:mm:ss";
    @synchronized(UNLock()) {
        if (!gNotifLog) gNotifLog = [NSMutableArray array];
        [gNotifLog addObject:[NSString stringWithFormat:@"%@ %@", [formatter stringFromDate:[NSDate date]], line]];
        while (gNotifLog.count > 30) [gNotifLog removeObjectAtIndex:0];
    }
}

static id UNGetter(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException* exception) {
        return nil;
    }
}

static long long UNNumber(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return 0;
    @try {
        const char* type = [object methodSignatureForSelector:selector].methodReturnType;
        if (type[0] == 'q' || type[0] == 'Q' || type[0] == 'l' || type[0] == 'L' || type[0] == 'i' || type[0] == 'I') {
            return ((long long (*)(id, SEL))objc_msgSend)(object, selector);
        }
        if (type[0] == '@') {
            id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
            return [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0;
        }
    } @catch (__unused NSException* exception) {
    }
    return 0;
}

static NSString* UNAccountID(id account) {
    long long userID = UNNumber(account, @"userID");
    if (userID <= 0) userID = UNNumber(UNGetter(account, @"user"), @"userID");
    return userID > 0 ? [NSString stringWithFormat:@"%lld", userID] : nil;
}

static id UNCurrentAccount(void) {
    Class hostClass = objc_getClass("T1HostViewController");
    if (!hostClass || ![hostClass respondsToSelector:@selector(sharedHostViewController)]) return nil;
    id host = ((id (*)(id, SEL))objc_msgSend)(hostClass, @selector(sharedHostViewController));
    return UNGetter(host, @"currentAccount");
}

static id UNAccountForID(NSString* userID) {
    Class twitterClass = objc_getClass("TFNTwitter");
    if (!twitterClass || ![twitterClass respondsToSelector:@selector(sharedTwitter)] || userID.length == 0) return nil;
    id twitter = ((id (*)(id, SEL))objc_msgSend)(twitterClass, @selector(sharedTwitter));
    id accounts = UNGetter(twitter, @"accounts");
    if (![accounts isKindOfClass:[NSArray class]]) return nil;
    for (id account in accounts) {
        if ([UNAccountID(account) isEqualToString:userID]) return account;
    }
    return nil;
}

// The same rules as UnifiedTimeline.x: feature on, unified mode picked (unset
// = on), B set and not in use, and the account in use is A when A is set.
extern BOOL NFBUnifiedPartOn(NSString* part);

static BOOL UNActive(void) {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    if (![[defaults objectForKey:@"kemo_unified_exp"] boolValue]) return NO;
    if (!NFBUnifiedPartOn(@"notifications")) return NO;  // 7.3.185: its own switch
    id mode = [defaults objectForKey:@"kemo_unified_mode"];
    if (mode && ![mode boolValue]) return NO;
    NSString* bID = [defaults stringForKey:@"kemo_unified_b_id"];
    NSString* currentID = UNAccountID(UNCurrentAccount());
    if (bID.length == 0 || currentID.length == 0 || [bID isEqualToString:currentID]) return NO;
    // 7.3.153: a saved A is required, as in UnifiedTimeline.x (it used to
    // count as on with only B saved, on any account that was not B).
    NSString* aID = [defaults stringForKey:@"kemo_unified_a_id"];
    return aID.length > 0 && ![aID isEqualToString:bID] && [aID isEqualToString:currentID];
}

// B's account, only if it really is B's and not the one in use.
static id UNBAccount(void) {
    NSString* bID = [[NSUserDefaults standardUserDefaults] stringForKey:@"kemo_unified_b_id"];
    id account = UNAccountForID(bID);
    if (!account || ![UNAccountID(account) isEqualToString:bID]) return nil;
    if (account == UNCurrentAccount()) return nil;
    return account;
}

static UIWindow* UNKeyWindow(void) {
    for (UIScene* scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow* window in ((UIWindowScene*)scene).windows) {
            if (window.isKeyWindow) return window;
        }
    }
    return nil;
}

// MARK: - Summaries

static BOOL UNLooksUseful(NSString* name) {
    if ([name containsString:@":"] || [name hasPrefix:@"_"] || [name hasPrefix:@"."]) return NO;
    for (NSString* bad in @[ @"set", @"init", @"dealloc", @"copy", @"mutableCopy", @"new", @"alloc", @"load", @"refresh",
                             @"mark", @"remove", @"delete", @"send", @"perform", @"dismiss", @"reset", @"clear", @"update",
                             @"start", @"stop", @"cancel", @"invalidate", @"fetch", @"request", @"retain", @"release",
                             @"autorelease" ]) {
        if ([name hasPrefix:bad]) return NO;
    }
    for (NSString* word in @[ @"ntry", @"ort", @"tatus", @"otif", @"ser", @"ime", @"ecipient", @"arget", @"ocial",
                              @"ID", @"Id" ]) {
        if ([name rangeOfString:word].location != NSNotFound) return YES;
    }
    return NO;
}

// Zero-argument getters of an object's class chain that look useful, with
// their values (object class or short text, numbers, BOOLs).
static NSString* UNDescribeGetters(id object) {
    NSMutableArray* parts = [NSMutableArray array];
    NSMutableSet* seen = [NSMutableSet set];
    for (Class cls = [object class]; cls && cls != [NSObject class] && parts.count < 14; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Method* methods = class_copyMethodList(cls, &count);
        for (unsigned int i = 0; i < count && parts.count < 14; i++) {
            SEL selector = method_getName(methods[i]);
            NSString* name = NSStringFromSelector(selector);
            if ([seen containsObject:name] || !UNLooksUseful(name)) continue;
            [seen addObject:name];
            if (method_getNumberOfArguments(methods[i]) != 2) continue;
            char type[64] = {0};
            method_getReturnType(methods[i], type, sizeof(type));
            NSString* value = nil;
            @try {
                if (type[0] == '@') {
                    id result = ((id (*)(id, SEL))objc_msgSend)(object, selector);
                    if (!result) {
                        value = @"nil";
                    } else if ([result isKindOfClass:[NSString class]]) {
                        NSString* text = result;
                        value = [NSString stringWithFormat:@"\"%@\"", text.length > 40 ? [[text substringToIndex:40] stringByAppendingString:@"…"] : text];
                    } else if ([result isKindOfClass:[NSNumber class]]) {
                        value = [result stringValue];
                    } else if ([result respondsToSelector:@selector(count)] && [result isKindOfClass:[NSArray class]]) {
                        value = [NSString stringWithFormat:@"%@[%lu]", NSStringFromClass([result class]), (unsigned long)[result count]];
                    } else {
                        value = NSStringFromClass([result class]);
                    }
                } else if (type[0] == 'q' || type[0] == 'Q' || type[0] == 'l' || type[0] == 'L') {
                    value = [NSString stringWithFormat:@"%lld", ((long long (*)(id, SEL))objc_msgSend)(object, selector)];
                } else if (type[0] == 'i' || type[0] == 'I') {
                    value = [NSString stringWithFormat:@"%d", ((int (*)(id, SEL))objc_msgSend)(object, selector)];
                } else if (type[0] == 'B' || type[0] == 'c') {
                    value = ((BOOL (*)(id, SEL))objc_msgSend)(object, selector) ? @"YES" : @"NO";
                } else {
                    continue;
                }
            } @catch (__unused NSException* exception) {
                value = @"(threw)";
            }
            [parts addObject:[NSString stringWithFormat:@"%@=%@", name, value]];
        }
        free(methods);
    }
    return [parts componentsJoinedByString:@" "];
}

static NSString* UNSummarise(NSArray* sections) {
    NSMutableString* out = [NSMutableString string];
    NSMutableDictionary<NSString*, NSNumber*>* counts = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSMutableArray*>* samples = [NSMutableDictionary dictionary];
    NSUInteger wrapped = 0;
    for (id section in sections) {
        if (![section isKindOfClass:[NSArray class]]) continue;
        for (id item in section) {
            id model = unwrapDataViewItem(item);
            if (model != item) wrapped++;
            NSString* name = NSStringFromClass([model class]) ?: @"?";
            counts[name] = @(counts[name].integerValue + 1);
            NSMutableArray* list = samples[name];
            if (!list) samples[name] = list = [NSMutableArray array];
            if (list.count < 8) [list addObject:model];
        }
    }
    [out appendFormat:@"sections=%lu wrapped=%lu classes=%@\n", (unsigned long)sections.count, (unsigned long)wrapped,
                      [counts.description stringByReplacingOccurrencesOfString:@"\n" withString:@" "]];
    for (NSString* name in samples) {
        [out appendFormat:@"  %@:\n", name];
        for (id model in samples[name]) {
            NSString* getters = nil;
            @try {
                getters = UNDescribeGetters(model);
            } @catch (__unused NSException* exception) {
                getters = @"(threw)";
            }
            [out appendFormat:@"    %@\n", getters.length ? getters : @"(no useful getters)"];
        }
    }
    return out;
}

static BOOL UNIsInside(UIViewController* controller, UIViewController* ancestor) {
    for (UIViewController* parent = controller; parent; parent = parent.parentViewController) {
        if (parent == ancestor) return YES;
    }
    return NO;
}

// MARK: - When each row happened (diagnostics for a later time-ordered mix)

static BOOL UNIsNotificationModel(id item) {
    NSString* name = NSStringFromClass([item class]);
    return [name isEqualToString:@"TwitterURT.URTTimelineNotificationViewModel"] ||
           [name isEqualToString:@"_TtC10TwitterURT32URTTimelineNotificationViewModel"];
}

static BOOL UNIsStatusModel(id item) {
    return [NSStringFromClass([item class]) isEqualToString:@"URTTimelineStatusItemViewModel"];
}

// Where a Swift ivar lives in an object; NULL unless it lies inside the instance.
static void* UNIvarAddress(id object, const char* name) {
    if (!object) return NULL;
    Class cls = object_getClass(object);
    Ivar ivar = class_getInstanceVariable(cls, name);
    if (!ivar) return NULL;
    ptrdiff_t offset = ivar_getOffset(ivar);
    if (offset < (ptrdiff_t)sizeof(void*) || (size_t)offset + sizeof(int64_t) > class_getInstanceSize(cls)) return NULL;
    return (uint8_t*)(__bridge void*)object + offset;
}

// A notification row's time in ms since 1970: the view model's `notification`
// ivar (a TFSURTNotification, checked before it is used as an object) and its
// `timestampMilliseconds` ivar. The ivars are Swift's and carry no type in the
// dump, so the value is only taken when it reads as a plausible time; 0 and
// the reason otherwise.
static long long UNNotificationStamp(id model, NSString** shape) {
    void* address = UNIvarAddress(model, "notification");
    if (!address) {
        if (shape) *shape = @"no notification ivar";
        return 0;
    }
    uintptr_t raw = 0;
    memcpy(&raw, address, sizeof(raw));
    if (raw == 0 || (raw & 7) != 0 || (raw >> 56) != 0 || malloc_size((const void*)raw) < 16) {
        if (shape) *shape = @"notification ivar is not a heap object";
        return 0;
    }
    Class wanted = objc_getClass("TFSURTNotification");
    id notification = (__bridge id)(void*)raw;
    if (!wanted || object_getClass(notification) != wanted) {
        if (shape) *shape = @"notification ivar is not a TFSURTNotification";
        return 0;
    }
    void* field = UNIvarAddress(notification, "timestampMilliseconds");
    if (!field) {
        if (shape) *shape = @"no timestampMilliseconds ivar";
        return 0;
    }
    int64_t value = 0;
    memcpy(&value, field, sizeof(value));
    if (value > 1000000000000LL && value < 4000000000000LL) {
        if (shape) *shape = @"integer ms";
        return value;
    }
    double real = 0;
    memcpy(&real, field, sizeof(real));
    if (real > 1.0e12 && real < 4.0e12) {
        if (shape) *shape = @"double ms";
        return (long long)real;
    }
    if (real > 1.2e9 && real < 4.0e9) {
        if (shape) *shape = @"double s since 1970";
        return (long long)(real * 1000.0);
    }
    if (real > 2.0e8 && real <= 1.2e9) {
        if (shape) *shape = @"double s since 2001";
        return (long long)((real + 978307200.0) * 1000.0);
    }
    if (shape) *shape = [NSString stringWithFormat:@"unreadable value %lld", (long long)value];
    return 0;
}

// How many rows of a list can be dated, and whether X's order is by that date.
static NSString* UNDatedNote(NSArray* sections) {
    NSUInteger notifications = 0, notificationsDated = 0, statuses = 0, statusesDated = 0, breaks = 0;
    long long previous = LLONG_MAX;
    NSString* shape = @"-";
    @try {
        for (id section in sections) {
            if (![section isKindOfClass:[NSArray class]]) continue;
            for (id item in section) {
                id model = unwrapDataViewItem(item);
                long long stamp = 0;
                if (UNIsNotificationModel(model)) {
                    notifications++;
                    NSString* how = nil;
                    stamp = UNNotificationStamp(model, &how);
                    if (how) shape = how;
                    if (stamp > 0) notificationsDated++;
                } else if (UNIsStatusModel(model)) {
                    statuses++;
                    long long statusID = UNNumber(model, @"statusID");
                    if (statusID > (1LL << 41)) {
                        // A snowflake ID carries its time.
                        stamp = (statusID >> 22) + 1288834974657LL;
                        statusesDated++;
                    }
                } else {
                    continue;
                }
                if (stamp > 0) {
                    if (stamp > previous) breaks++;
                    previous = stamp;
                }
            }
        }
    } @catch (__unused NSException* exception) {
        shape = @"(threw)";
    }
    return [NSString stringWithFormat:@"  dated: notifications %lu/%lu (%@) statuses %lu/%lu, order breaks %lu\n",
                                      (unsigned long)notificationsDated, (unsigned long)notifications, shape,
                                      (unsigned long)statusesDated, (unsigned long)statuses, (unsigned long)breaks];
}

// MARK: - B's screen off screen

// X's own notifications screen for B; nil unless it was made and holds B's account.
static UIViewController* UNMakeBScreen(id b) {
    Class screenClass = objc_getClass("T1NotificationsViewController");
    Class bridgeClass = objc_getClass("T1URTNotificationsInteractionsTimelineBridge");
    SEL makeScreen = NSSelectorFromString(@"initWithAccount:interactionsTimelineBridge:");
    SEL makeBridge = NSSelectorFromString(@"initWithAccount:");
    if (!b || !screenClass || !bridgeClass || ![screenClass instancesRespondToSelector:makeScreen] ||
        ![bridgeClass instancesRespondToSelector:makeBridge]) {
        UNLog([NSString stringWithFormat:@"cannot make B screen (B=%d screen=%d bridge=%d)", b != nil, screenClass != nil,
                                         bridgeClass != nil]);
        return nil;
    }
    UIViewController* controller = nil;
    @try {
        id bridge = ((id (*)(id, SEL, id))objc_msgSend)([bridgeClass alloc], makeBridge, b);
        controller = ((id (*)(id, SEL, id, id))objc_msgSend)([screenClass alloc], makeScreen, b, bridge);
    } @catch (NSException* exception) {
        UNLog([NSString stringWithFormat:@"making B screen threw %@", exception.name]);
        return nil;
    }
    // Only B's: never read (or show) anything here under another account.
    if (![controller isKindOfClass:[UIViewController class]] ||
        ![UNAccountID(UNGetter(controller, @"account")) isEqualToString:UNAccountID(b)]) {
        UNLog(@"B screen not made, or not B's; stopped");
        return nil;
    }
    return controller;
}

static void UNTearDown(NSString* why) {
    UIViewController* controller = gBNotifController;
    if (!controller) return;
    @try {
        [controller beginAppearanceTransition:NO animated:NO];
        [controller.view removeFromSuperview];
        [controller endAppearanceTransition];
    } @catch (__unused NSException* exception) {
    }
    [gBNotifHost removeFromSuperview];
    gBNotifHost = nil;
    gBNotifController = nil;
    UNLog([NSString stringWithFormat:@"B screen closed (%@, %lu updates)", why, (unsigned long)gBNotifArrivals]);
}

static void UNReadB(BOOL pulled) {
    // 7.3.151: not while B's screen is shown on screen (it is the fresher read).
    // The 10 minutes hold across relaunches (the time is saved); the user's
    // own pull-to-refresh on A's list reads again after 30s.
    if (gBNotifController || gBLive || !UNActive()) return;
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    if (gBNotifLast <= 0) {
        double saved = [defaults doubleForKey:kNotifLastReadKey];
        if (saved > 0 && saved <= CFAbsoluteTimeGetCurrent()) gBNotifLast = saved;
    }
    if (gBNotifLast > 0 && CFAbsoluteTimeGetCurrent() - gBNotifLast < (pulled ? 30 : kNotifEvery)) return;
    id b = UNBAccount();
    UIWindow* window = UNKeyWindow();
    if (!b || !window) {
        UNLog([NSString stringWithFormat:@"cannot read B (B=%d window=%d)", b != nil, window != nil]);
        return;
    }
    gBNotifLast = CFAbsoluteTimeGetCurrent();
    [defaults setDouble:gBNotifLast forKey:kNotifLastReadKey];
    UIViewController* controller = UNMakeBScreen(b);
    if (!controller) return;
    gBNotifHost = [[UIView alloc] initWithFrame:CGRectMake(-4000, 0, CGRectGetWidth(window.bounds), CGRectGetHeight(window.bounds))];
    gBNotifHost.userInteractionEnabled = NO;
    gBNotifHost.clipsToBounds = YES;
    gBNotifHost.accessibilityElementsHidden = YES;
    [window insertSubview:gBNotifHost atIndex:0];
    gBNotifController = controller;
    gBNotifArrivals = 0;
    @try {
        controller.view.frame = gBNotifHost.bounds;
        [controller beginAppearanceTransition:YES animated:NO];
        [gBNotifHost addSubview:controller.view];
        [controller endAppearanceTransition];
    } @catch (NSException* exception) {
        UNLog([NSString stringWithFormat:@"showing B screen threw %@", exception.name]);
        UNTearDown(@"threw");
        return;
    }
    UNLog(pulled ? @"B screen open off screen (A pulled to refresh)" : @"B screen open off screen");
    __weak UIViewController* weakController = controller;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kNotifLife * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakController && weakController == gBNotifController) UNTearDown(@"time");
    });
}

// MARK: - The A | B switch and B's screen on screen (7.3.151)

static BOOL UNFilterIsB(void) {
    return [[[NSUserDefaults standardUserDefaults] stringForKey:kNotifFilterKey] isEqualToString:@"b"];
}

// 7.3.199, a bonus (the user: left and right halves, only while switched on,
// small text is fine): A's notifications on the left, B's on the right, each
// a notifications screen of X's own for that account, drawn at 0.62 so a
// phone-width layout fits in half the width. kemo_unified_split, off unless
// turned on in the A/B 통합 모드 page.
static NSString* const kSplitKey = @"kemo_unified_split";
static BOOL UNSplitOn(void) {
    return [[[NSUserDefaults standardUserDefaults] objectForKey:kSplitKey] boolValue];
}
static BOOL gLiveSplit;            // what B's cover was made as
static UIViewController* gALive;   // A's own screen in the left half
static __weak UIView* gAPane;
static __weak UIView* gBPane;
// Which half was touched last: both halves are in one cover, and a tweet or
// a reply from the left half must never be taken for B's (the user's first
// rule: never act as the wrong account).
static NSInteger gSplitTouchSide;  // 0 none, 1 A, 2 B
static CFAbsoluteTime gSplitTouchAt;
static NSString* gSplitNote = @"off";

// Outside the halves: YES. In them: only when the last touch was in B's half.
static BOOL UNSplitSaysB(void) {
    if (!gLiveSplit) return YES;
    return gSplitTouchSide == 2 && CFAbsoluteTimeGetCurrent() - gSplitTouchAt < 60;
}

// What was learnt from B's list belongs to one (account in use, B) pair.
static void UNEnsurePair(void) {
    NSString* key = [NSString stringWithFormat:@"%@|%@", UNAccountID(UNCurrentAccount()) ?: @"-",
                                               [[NSUserDefaults standardUserDefaults] stringForKey:@"kemo_unified_b_id"] ?: @"-"];
    if ([key isEqualToString:gNotifPairKey]) return;
    BOOL changed = gNotifPairKey != nil;
    gNotifPairKey = key;
    [gBNotifStatusIDs removeAllObjects];
    gBSeenSignature = nil;
    if (changed) UNLog(@"account pair changed; B's notification tweet ids cleared");
}

// The unread number the dock (AccountBubbles.x) last saved for an account.
static NSNumber* UNDockStored(NSString* accountID) {
    NSDictionary* counts = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kDockCountsKey];
    id value = accountID.length ? counts[accountID] : nil;
    return [value isKindOfClass:[NSNumber class]] ? value : nil;
}

// B's screen on screen is only B's while unified is on for this pair, the
// switch says B, and the screen still holds that B.
static BOOL UNLiveValid(void) {
    if (!gBLive || !gBLiveOwner || !gBLiveParent) return NO;
    if (!UNActive() || !(UNFilterIsB() || UNSplitOn())) return NO;
    // 7.3.199: made as halves or as B alone, it is made again when that changes.
    if (gLiveSplit != UNSplitOn()) return NO;
    if (gLiveSplit && (!gALive || ![UNAccountID(UNGetter(gALive, @"account")) isEqualToString:UNAccountID(UNCurrentAccount())])) {
        return NO;
    }
    id b = UNBAccount();
    return b && [UNAccountID(b) isEqualToString:gBLiveOwner] &&
           [UNAccountID(UNGetter(gBLive, @"account")) isEqualToString:gBLiveOwner];
}

static void UNRefreshFilter(void);

static void UNRemoveLive(NSString* why) {
    UIViewController* controller = gBLive;
    if (!controller) return;
    gBLive = nil;
    UIViewController* aScreen = gALive;
    gALive = nil;
    gLiveSplit = NO;
    gSplitTouchSide = 0;
    if (aScreen) {
        @try {
            [aScreen willMoveToParentViewController:nil];
            [aScreen.view removeFromSuperview];
            [aScreen removeFromParentViewController];
        } @catch (__unused NSException* exception) {
        }
    }
    @try {
        [controller willMoveToParentViewController:nil];
        [controller.view removeFromSuperview];
        [controller removeFromParentViewController];
    } @catch (__unused NSException* exception) {
    }
    [gBLiveHost removeFromSuperview];
    gBLiveHost = nil;
    gBLiveParent = nil;
    gBLiveOwner = nil;
    gBLiveTop = nil;
    gBLiveSections = nil;
    UNLog([NSString stringWithFormat:@"B screen removed (%@, %lu updates)", why, (unsigned long)gBLiveUpdates]);
}

// Holds B's screen over A's list. Once it is no longer B's it takes no touch
// (the touch goes to A's own list underneath) and is taken away.
@interface NFBNotifBHost : UIView
@end

@implementation NFBNotifBHost

- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    if (self != gBLiveHost || !UNLiveValid()) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!UNLiveValid()) UNRemoveLive(@"no longer B's");
        });
        return nil;
    }
    UIView* hit = [super hitTest:point withEvent:event];
    if (gLiveSplit && hit) {
        UIView* bPane = gBPane;
        UIView* aPane = gAPane;
        NSInteger side = 0;
        if (bPane && CGRectContainsPoint(bPane.frame, point)) side = 2;
        else if (aPane && CGRectContainsPoint(aPane.frame, point)) side = 1;
        if (side) {
            gSplitTouchSide = side;
            gSplitTouchAt = CFAbsoluteTimeGetCurrent();
        }
    }
    return hit;
}

@end

// A's own list on screen (a table or collection view), not anything of B's.
static UIScrollView* UNListScrollView(UIView* view, int depth) {
    if (!view || depth > 12 || view == gBLiveHost || view.hidden) return nil;
    if (([view isKindOfClass:[UITableView class]] || [view isKindOfClass:[UICollectionView class]]) && view.window &&
        CGRectGetHeight(view.bounds) > 200) {
        return (UIScrollView*)view;
    }
    for (UIView* sub in view.subviews) {
        UIScrollView* found = UNListScrollView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

// B's screen covers A's whole notifications screen, under the bars as A's own
// list is, so X's B screen works out its own insets the way A's does.
// 7.3.182 (device screenshot of 7.3.181): it was cut to what A's list shows
// between the bars, and X's B screen then kept a second top inset of its own
// for the bar and the 모두 / 멘션 strip, an empty band above B's first row;
// cut off at the bar, B's list also could not scroll under the glass bar or
// pull to refresh the way A's does. The 2pt B line stays at the bar's edge.
static UIView* UNLiveLine(void) {
    for (UIView* sub in gBLiveHost.subviews) {
        if (sub.tag == kFilterTag + 1) return sub;
    }
    return nil;
}

// 7.3.197: B's own 모두 / 멘션 tabs. X gives a notifications screen's tab
// strip to the bar (-[T1NotificationsViewController tfn_navigationBarAccessoryView]),
// and the bar only asks A's screen, so B's screen kept an empty band where
// A has its tabs (the user's report). 7.3.196 moved B's strip view into A's
// and hid A's parts: nothing showed, and A's tabs stayed gone after going
// back to A. Now A's strip is never touched: our own tabs, drawn in X's tone,
// sit in B's cover over the band and drive B's own tab controller
// (_TtC10TFNUISwift29LegacySegmentedViewController in B's screen, 12.48 dump:
// numberOfTabs, selectedIndex, setSelectedIndex:animated:,
// fractionalSelectedIndex, barHeight). The underline follows B's own paging
// when the user swipes between B's pages.
static const NSInteger kBTabsTag = 0x4E464254;  // "NFBT"
static NSString* gStripNote = @"-";

static UIViewController* UNSegmentedIn(UIViewController* screen) {
    static Class segmentedClass;
    if (!segmentedClass) segmentedClass = objc_getClass("_TtC10TFNUISwift29LegacySegmentedViewController");
    if (!segmentedClass || !screen) return nil;
    NSMutableArray<UIViewController*>* queue = [NSMutableArray arrayWithObject:screen];
    for (NSUInteger i = 0; i < queue.count && i < 24; i++) {
        if ([queue[i] isKindOfClass:segmentedClass]) return queue[i];
        [queue addObjectsFromArray:queue[i].childViewControllers];
    }
    return nil;
}

static UIViewController* UNBSegmented(void) {
    return UNSegmentedIn(gBLive);
}

static NSInteger UNSegInteger(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return -1;
    @try {
        return ((NSInteger (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException* exception) {
        return -1;
    }
}

static double UNSegDouble(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return -1;
    @try {
        return ((double (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException* exception) {
        return -1;
    }
}

// The tab's title from B's screen (its data source), else X's usual names.
static NSString* UNTabTitle(UIViewController* segmented, NSInteger index, NSInteger count) {
    SEL describe = NSSelectorFromString(@"segmentedViewController:descriptorAtIndex:");
    UIViewController* screen = gBLive;
    if (screen && [screen respondsToSelector:describe]) {
        @try {
            id descriptor = ((id (*)(id, SEL, id, NSInteger))objc_msgSend)(screen, describe, segmented, index);
            for (NSString* name in @[ @"title", @"text", @"label", @"name" ]) {
                id title = UNGetter(descriptor, name);
                if ([title isKindOfClass:[NSString class]] && [title length]) return title;
                if ([title isKindOfClass:[NSAttributedString class]] && [title length]) return [title string];
            }
        } @catch (__unused NSException* exception) {
        }
    }
    NSArray<NSString*>* names = count == 3 ? @[ @"모두", @"인증됨", @"멘션" ] : @[ @"모두", @"멘션" ];
    return index < (NSInteger)names.count ? names[index] : [NSString stringWithFormat:@"%ld", (long)index + 1];
}

@interface NFBBTabsView : UIView
@property (nonatomic, strong) NSArray<UIButton*>* buttons;
@property (nonatomic, strong) UIView* underline;
@property (nonatomic, strong) UIView* hairline;
@property (nonatomic, strong) CADisplayLink* follow;
@property (nonatomic, assign) double shownIndex;
- (void)rebuild:(NSInteger)count segmented:(UIViewController*)segmented;
@end

@implementation NFBBTabsView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.tag = kBTabsTag;
        self.backgroundColor = [UIColor systemBackgroundColor];
        _underline = [UIView new];
        _underline.layer.cornerRadius = 2;
        _underline.layer.cornerCurve = kCACornerCurveContinuous;
        _underline.backgroundColor = NFBUnifiedBColor() ?: [UIColor systemBlueColor];
        [self addSubview:_underline];
        _hairline = [UIView new];
        _hairline.backgroundColor = [UIColor separatorColor];
        [self addSubview:_hairline];
        _shownIndex = -1;
    }
    return self;
}

- (void)rebuild:(NSInteger)count segmented:(UIViewController*)segmented {
    for (UIButton* button in self.buttons) [button removeFromSuperview];
    NSMutableArray<UIButton*>* buttons = [NSMutableArray array];
    for (NSInteger i = 0; i < count; i++) {
        UIButton* button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = i;
        [button setTitle:UNTabTitle(segmented, i, count) forState:UIControlStateNormal];
        button.titleLabel.font = NFBXFont(15, UIFontWeightBold);
        [button setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
        [button addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [self insertSubview:button belowSubview:self.underline];
        [buttons addObject:button];
    }
    self.buttons = buttons;
    self.shownIndex = -1;
    [self setNeedsLayout];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self.follow invalidate];
    self.follow = nil;
    if (self.window) {
        self.follow = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
        [self.follow addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)removeFromSuperview {
    [self.follow invalidate];
    self.follow = nil;
    [super removeFromSuperview];
}

- (void)tick {
    if (!self.window || self.hidden) return;
    double index = UNSegDouble(UNBSegmented(), @"fractionalSelectedIndex");
    if (index < 0) index = UNSegInteger(UNBSegmented(), @"selectedIndex");
    if (index < 0 || fabs(index - self.shownIndex) < 0.001) return;
    self.shownIndex = index;
    [self placeUnderline];
}

- (void)placeUnderline {
    NSInteger count = self.buttons.count;
    if (count == 0) return;
    double index = MAX(0, MIN((double)count - 1, self.shownIndex < 0 ? 0 : self.shownIndex));
    NSInteger lower = (NSInteger)floor(index), upper = MIN(count - 1, lower + 1);
    double t = index - lower;
    UIButton* a = self.buttons[lower];
    UIButton* b = self.buttons[upper];
    CGFloat aWidth = MAX(24, [a.titleLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, 30)].width);
    CGFloat bWidth = MAX(24, [b.titleLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, 30)].width);
    CGFloat width = aWidth + (bWidth - aWidth) * t;
    CGFloat mid = a.center.x + (b.center.x - a.center.x) * t;
    CGFloat height = CGRectGetHeight(self.bounds);
    self.underline.frame = CGRectMake(mid - width / 2, height - 4, width, 4);
    NSInteger chosen = (NSInteger)lround(index);
    for (UIButton* button in self.buttons) {
        UIColor* color = button.tag == chosen ? [UIColor labelColor] : [UIColor secondaryLabelColor];
        if (![[button titleColorForState:UIControlStateNormal] isEqual:color]) [button setTitleColor:color forState:UIControlStateNormal];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
    NSInteger count = self.buttons.count;
    for (NSInteger i = 0; i < count; i++) {
        self.buttons[i].frame = CGRectMake(width * i / count, 0, width / count, height);
    }
    CGFloat pixel = 1.0 / MAX(1, self.window.screen.scale ?: [UIScreen mainScreen].scale);
    self.hairline.frame = CGRectMake(0, height - pixel, width, pixel);
    [self bringSubviewToFront:self.underline];
    [self placeUnderline];
}

- (void)tapped:(UIButton*)button {
    UIViewController* segmented = UNBSegmented();
    if (!segmented || !UNLiveValid()) return;
    NSInteger now = UNSegInteger(segmented, @"selectedIndex");
    SEL choose = NSSelectorFromString(@"setSelectedIndex:animated:");
    if (button.tag == now) {
        // X's own tabs: a tap on the tab in use goes to the top of its list.
        UIScrollView* list = UNGetter(segmented, @"currentPageContentScrollView");
        if ([list isKindOfClass:[UIScrollView class]]) {
            [list setContentOffset:CGPointMake(list.contentOffset.x, -list.adjustedContentInset.top) animated:YES];
        }
        return;
    }
    if (![segmented respondsToSelector:choose]) return;
    NFBHapticSelect();
    @try {
        ((void (*)(id, SEL, NSInteger, BOOL))objc_msgSend)(segmented, choose, button.tag, YES);
    } @catch (NSException* exception) {
        UNLog([NSString stringWithFormat:@"B tab %ld threw %@", (long)button.tag, exception.name]);
    }
}

@end

// X's tab bar view (LegacySegmentedTabBarView, the type of
// LegacySegmentedViewController.tabBarView in the 12.48 dump).
static Class UNTabBarClass(void) {
    static Class tabBarClass;
    if (!tabBarClass) tabBarClass = objc_getClass("_TtC10TFNUISwift25LegacySegmentedTabBarView");
    return tabBarClass;
}

// A's tab bar on screen, found by looking only: 7.3.196 and 7.3.197 asked
// A's screen for -tfn_navigationBarAccessoryView, and after that A's tabs
// were gone on going back to A (the user, twice). That getter hands the strip
// over to whoever asks; it is never called on A's screen again.
static UIView* UNFindATabBar(UIView* view, UIView* skip, int depth) {
    Class tabBarClass = UNTabBarClass();
    if (!tabBarClass || !view || view == skip || depth > 30) return nil;
    if ([view isKindOfClass:tabBarClass] && !view.hidden && view.alpha > 0.01) return view;
    for (UIView* sub in view.subviews) {
        UIView* found = UNFindATabBar(sub, skip, depth + 1);
        if (found) return found;
    }
    return nil;
}

// Where the band is: where A's tabs are, or, when they are not to be found,
// just above where B's list starts.
static CGRect UNBandRect(UIViewController* parent, UIView* host, UIViewController* segmented, NSString** how) {
    CGFloat barHeight = UNSegDouble(segmented, @"barHeight");
    UIView* aTabs = UNFindATabBar(host.window, host, 0);
    if (aTabs && CGRectGetHeight(aTabs.bounds) >= 20 && CGRectGetHeight(aTabs.bounds) <= 80) {
        CGRect rect = [aTabs convertRect:aTabs.bounds toView:host];
        *how = [NSString stringWithFormat:@"A's tab bar (in %@)", NSStringFromClass([aTabs.superview class])];
        rect.origin.x = 0;
        rect.size.width = CGRectGetWidth(host.bounds);
        return rect;
    }
    UIScrollView* list = UNGetter(segmented, @"currentPageContentScrollView");
    if (![list isKindOfClass:[UIScrollView class]] || !list.window) {
        *how = @"no A tab bar, no B list";
        return CGRectNull;
    }
    if (barHeight < 20 || barHeight > 80) barHeight = 44;
    CGFloat top = CGRectGetMinY([list.superview convertRect:list.frame toView:host]) + list.adjustedContentInset.top;
    *how = [NSString stringWithFormat:@"above B's list (bar %.0f)", barHeight];
    return CGRectMake(0, top - barHeight, CGRectGetWidth(host.bounds), barHeight);
}

static void UNPlaceBTabs(UIViewController* parent, UIView* host) {
    NFBBTabsView* tabs = nil;
    for (UIView* sub in host.subviews) {
        if (sub.tag == kBTabsTag && [sub isKindOfClass:[NFBBTabsView class]]) tabs = (NFBBTabsView*)sub;
    }
    UIViewController* segmented = UNBSegmented();
    NSInteger count = UNSegInteger(segmented, @"numberOfTabs");
    if (!segmented || count < 2 || count > 5) {
        tabs.hidden = YES;
        gStripNote = segmented ? [NSString stringWithFormat:@"B's tabs: %ld", (long)count] : @"B's tab controller not found";
        return;
    }
    NSString* how = @"?";
    CGRect band = UNBandRect(parent, host, segmented, &how);
    if (CGRectIsNull(band) || CGRectGetMinY(band) < -1 || CGRectGetMaxY(band) > CGRectGetHeight(host.bounds) / 2) {
        tabs.hidden = YES;
        gStripNote = [NSString stringWithFormat:@"no band (%@, %@)", how, NSStringFromCGRect(band)];
        return;
    }
    // 7.3.198: X's own tab bar of B's tab controller (the user: same look as
    // A's, X's own, not a look-alike). It is B's, wired to B's controller, so
    // taps and the underline are X's own; ours stays only as the fallback.
    UIView* xTabs = UNGetter(segmented, @"tabBarView");
    if ([xTabs isKindOfClass:[UIView class]] && (!UNTabBarClass() || [xTabs isKindOfClass:UNTabBarClass()])) {
        tabs.hidden = YES;
        if (xTabs.superview != host) {
            [xTabs removeFromSuperview];
            xTabs.translatesAutoresizingMaskIntoConstraints = YES;
            [host addSubview:xTabs];
        }
        if (!CGRectEqualToRect(xTabs.frame, band)) {
            xTabs.frame = band;
            [xTabs setNeedsLayout];
            [xTabs layoutIfNeeded];
        }
        if (xTabs.hidden) xTabs.hidden = NO;
        if (xTabs.alpha < 1) xTabs.alpha = 1;
        if (!xTabs.backgroundColor) xTabs.backgroundColor = host.backgroundColor;
        UIView* line = UNLiveLine();
        if (line) [host insertSubview:xTabs belowSubview:line];
        gStripNote = [NSString stringWithFormat:@"X's tab bar (%@), %ld tabs at %@ from %@, B on tab %ld",
                                                NSStringFromClass([xTabs class]), (long)count, NSStringFromCGRect(band), how,
                                                (long)UNSegInteger(segmented, @"selectedIndex")];
        return;
    }
    if (!tabs) {
        tabs = [[NFBBTabsView alloc] initWithFrame:band];
        [host addSubview:tabs];
    }
    if (tabs.buttons.count != (NSUInteger)count) [tabs rebuild:count segmented:segmented];
    if (!CGRectEqualToRect(tabs.frame, band)) tabs.frame = band;
    tabs.hidden = NO;
    UIView* line = UNLiveLine();
    if (line) [host insertSubview:tabs belowSubview:line];
    gStripNote = [NSString stringWithFormat:@"ours (no X tab bar: %@), %ld tabs at %@ from %@, B on tab %ld",
                                            xTabs ? NSStringFromClass([xTabs class]) : @"nil", (long)count, NSStringFromCGRect(band), how,
                                            (long)UNSegInteger(segmented, @"selectedIndex")];
}

// 7.3.199: the two halves. Each half holds a view at 1/0.62 of the half's
// size drawn at 0.62, holding that screen's own X tab bar (모두 / 멘션, from
// its own tab controller) and, under it, the screen.
static const CGFloat kSplitScale = 0.62;
static const NSInteger kSplitWrapTag = 0x4E465357;     // "NFSW"
static const NSInteger kSplitDividerTag = 0x4E465344;  // "NFSD"

static void UNFitPane(UIView* pane, UIViewController* screen, CGRect frame) {
    if (!pane || !screen.isViewLoaded) return;
    if (!CGRectEqualToRect(pane.frame, frame)) pane.frame = frame;
    UIView* wrap = nil;
    for (UIView* sub in pane.subviews) {
        if (sub.tag == kSplitWrapTag) wrap = sub;
    }
    if (!wrap) return;
    CGSize logical = CGSizeMake(floor(CGRectGetWidth(frame) / kSplitScale), floor(CGRectGetHeight(frame) / kSplitScale));
    if (!CGSizeEqualToSize(wrap.bounds.size, logical) || wrap.transform.a != kSplitScale) {
        wrap.transform = CGAffineTransformIdentity;
        wrap.bounds = CGRectMake(0, 0, logical.width, logical.height);
        wrap.center = CGPointMake(CGRectGetWidth(frame) / 2, CGRectGetHeight(frame) / 2);
        wrap.transform = CGAffineTransformMakeScale(kSplitScale, kSplitScale);
    } else {
        CGPoint middle = CGPointMake(CGRectGetWidth(frame) / 2, CGRectGetHeight(frame) / 2);
        if (!CGPointEqualToPoint(wrap.center, middle)) wrap.center = middle;
    }
    UIViewController* segmented = UNSegmentedIn(screen);
    UIView* tabs = UNGetter(segmented, @"tabBarView");
    CGFloat bar = 0;
    if ([tabs isKindOfClass:[UIView class]] && (!UNTabBarClass() || [tabs isKindOfClass:UNTabBarClass()])) {
        bar = UNSegDouble(segmented, @"barHeight");
        if (bar < 20 || bar > 80) bar = 44;
        if (tabs.superview != wrap) {
            [tabs removeFromSuperview];
            tabs.translatesAutoresizingMaskIntoConstraints = YES;
            [wrap addSubview:tabs];
        }
        CGRect tabsFrame = CGRectMake(0, 0, logical.width, bar);
        if (!CGRectEqualToRect(tabs.frame, tabsFrame)) {
            tabs.frame = tabsFrame;
            [tabs setNeedsLayout];
        }
        if (tabs.hidden) tabs.hidden = NO;
        if (tabs.alpha < 1) tabs.alpha = 1;
        if (!tabs.backgroundColor) tabs.backgroundColor = pane.backgroundColor;
    }
    UIView* view = screen.view;
    CGRect viewFrame = CGRectMake(0, bar, logical.width, logical.height - bar);
    if (view.superview == wrap && !CGRectEqualToRect(view.frame, viewFrame)) view.frame = viewFrame;
}

static void UNLayoutSplit(UIViewController* parent, UIView* host) {
    CGFloat width = CGRectGetWidth(host.bounds), height = CGRectGetHeight(host.bounds);
    CGFloat top = parent.view.safeAreaInsets.top;
    // From the top of A's own 모두 / 멘션 strip, if it is under the cover.
    UIView* aTabs = UNFindATabBar(host.window, host, 0);
    NSString* from = @"safe area";
    if (aTabs && [aTabs isDescendantOfView:parent.view]) {
        CGFloat stripTop = CGRectGetMinY([aTabs convertRect:aTabs.bounds toView:host]);
        if (stripTop > 0 && stripTop < top) {
            top = stripTop;
            from = @"A's strip";
        }
    }
    CGFloat bottom = height - parent.view.safeAreaInsets.bottom;
    if (bottom - top < 200) {
        gSplitNote = [NSString stringWithFormat:@"too short (%.0f..%.0f)", top, bottom];
        return;
    }
    CGFloat half = floor((width - 1) / 2);
    CGRect aFrame = CGRectMake(0, top, half, bottom - top);
    CGRect bFrame = CGRectMake(width - half, top, half, bottom - top);
    UNFitPane(gAPane, gALive, aFrame);
    UNFitPane(gBPane, gBLive, bFrame);
    for (UIView* sub in host.subviews) {
        if (sub.tag != kSplitDividerTag) continue;
        CGRect line = CGRectMake(half, top, width - 2 * half, bottom - top);
        if (!CGRectEqualToRect(sub.frame, line)) sub.frame = line;
    }
    gSplitNote = [NSString stringWithFormat:@"on: halves %.0f wide from y %.0f (%@) to %.0f, drawn at %.2f", half, top, from, bottom,
                                            kSplitScale];
}

static void UNLayoutLive(void) {
    UIViewController* parent = gBLiveParent;
    UIView* host = gBLiveHost;
    if (!parent || !host || host.superview != parent.view) return;
    CGRect frame = parent.view.bounds;
    if (!CGRectEqualToRect(host.frame, frame)) host.frame = frame;
    UIView* screen = gBLive.isViewLoaded ? gBLive.view : nil;
    UIView* line = UNLiveLine();
    CGRect lineFrame = CGRectMake(0, parent.view.safeAreaInsets.top, CGRectGetWidth(host.bounds), 2);
    if (gLiveSplit) {
        @try {
            UNLayoutSplit(parent, host);
        } @catch (NSException* exception) {
            gSplitNote = [NSString stringWithFormat:@"layout threw %@", exception.name];
        }
        // B's colour along the top of B's half only.
        UIView* bPane = gBPane;
        if (bPane) lineFrame = CGRectMake(CGRectGetMinX(bPane.frame), CGRectGetMinY(bPane.frame), CGRectGetWidth(bPane.frame), 2);
    } else {
        if (screen && screen.superview == host && !CGRectEqualToRect(screen.frame, host.bounds)) screen.frame = host.bounds;
        @try {
            UNPlaceBTabs(parent, host);
        } @catch (__unused NSException* exception) {
            gStripNote = @"placing threw";
        }
    }
    if (line && !CGRectEqualToRect(line.frame, lineFrame)) line.frame = lineFrame;
    if (line && host.subviews.lastObject != line) [host bringSubviewToFront:line];
    UIView* filter = gFilterView;
    UIView* floating = filter.superview == parent.view ? filter : nil;
    NSArray<UIView*>* subviews = parent.view.subviews;
    if (floating) {
        if (subviews.lastObject != floating || subviews.count < 2 || subviews[subviews.count - 2] != host) {
            [parent.view bringSubviewToFront:host];
            [parent.view bringSubviewToFront:floating];
        }
    } else if (subviews.lastObject != host) {
        [parent.view bringSubviewToFront:host];
    }
}

// B's screen is what the user is looking at: A's notifications tab is the
// visible screen of its navigation stack and B's screen is in a window.
static BOOL UNLiveOnTop(void) {
    UIViewController* parent = gBLiveParent;
    if (!parent || !gAVisible || !gBLiveHost.window) return NO;
    UINavigationController* navigation = parent.navigationController;
    return !navigation || UNIsInside(parent, navigation.topViewController);
}

// The newest row of a list: a tweet's ID or a notification's impression ID.
static NSString* UNTopSignature(NSArray* sections) {
    for (id section in sections) {
        if (![section isKindOfClass:[NSArray class]]) continue;
        for (id item in section) {
            id model = unwrapDataViewItem(item);
            if (UNIsStatusModel(model)) {
                long long statusID = UNNumber(model, @"statusID");
                if (statusID > 0) return [NSString stringWithFormat:@"s%lld", statusID];
            } else if (UNIsNotificationModel(model)) {
                id impression = UNGetter(model, @"scribeItemImpressionID");
                if ([impression isKindOfClass:[NSString class]] && [impression length]) return [@"n" stringByAppendingString:impression];
            }
        }
    }
    return nil;
}

// MARK: B's unread number from X's server (7.3.233)
//
// B's badge was the number the dock had saved the last time X's account list
// was on screen, so it could be long out of date. X 12.53 asks its server for
// any signed-in account's numbers itself, as that account
// (+[TFNTwitterAccount updateBadgingFromServerForAccounts:…] from a recurring
// task and from its account list), and hands each answer to
//   -[TFNTwitterAccount _applyRemoteBadgeCountsWithNtab:dm:xchat:grokBot:total:date:]
// (ntab: the notifications tab's number alone; date: when it was asked).
// B's answers are read there, and the same request is made for B with X's own
//   -[TFNTwitterAccount fetchServerUnreadCountsUpdatingBadgingWithCompletion:]
// (block: ntab, xchat; nil when it failed) when the notifications tab opens or
// is pulled, and with home refreshes at most every 3 minutes. It is a read:
// nothing is marked seen by it.

static NSString* const kNotifBCountKey = @"kemo_unified_notif_b_count";  // {id, count}
static NSDate* gBSeenAt;       // when B's list was last looked at here
static NSDate* gBCountDate;    // when the number in use was asked for
static CFAbsoluteTime gBCountAsked;
static NSUInteger gBCountAsks, gBCountAnswers;
static NSString* gBCountNote = @"-";
static BOOL gBCountHooked;

static NSNumber* UNBServerCount(NSString* accountID) {
    NSDictionary* saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kNotifBCountKey];
    if (!accountID || ![saved[@"id"] isEqual:accountID]) return nil;
    return [saved[@"count"] isKindOfClass:[NSNumber class]] ? saved[@"count"] : nil;
}

static void UNTakeBCount(NSString* accountID, id ntab, NSDate* asked, NSString* how) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UNTakeBCount(accountID, ntab, asked, how);
        });
        return;
    }
    if (![ntab isKindOfClass:[NSNumber class]] || !accountID || !UNActive()) return;
    if (![accountID isEqualToString:UNAccountID(UNBAccount())]) return;
    // An answer asked for before B's list was looked at still counts those rows.
    if (gBSeenAt && [asked timeIntervalSinceDate:gBSeenAt] < 3) {
        gBCountNote = @"an answer from before B's list was seen was left out";
        return;
    }
    if (gBCountDate && [asked compare:gBCountDate] == NSOrderedAscending) return;
    gBCountDate = asked;
    gBCountAnswers++;
    NSNumber* count = @(MAX(0, [ntab integerValue]));
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    if (![count isEqual:UNBServerCount(accountID)]) {
        [defaults setObject:@{@"id" : accountID, @"count" : count} forKey:kNotifBCountKey];
    }
    // B's list is being looked at right now: this number is seen too.
    if (UNLiveValid() && UNLiveOnTop()) {
        [defaults setObject:@{@"id" : accountID, @"base" : count} forKey:kNotifSeenKey];
    }
    gBCountNote = [NSString stringWithFormat:@"%@ (%@)", count, how];
    UNUpdateBadgesSoon();
}

void NFBUnifiedAskBBadge(NSTimeInterval gap, NSString* why) {
    if (![NSThread isMainThread] || !UNActive()) return;
    if (gBCountAsked > 0 && CFAbsoluteTimeGetCurrent() - gBCountAsked < gap) return;
    id b = UNBAccount();
    NSString* bID = UNAccountID(b);
    SEL fetch = NSSelectorFromString(@"fetchServerUnreadCountsUpdatingBadgingWithCompletion:");
    Method method = b ? class_getInstanceMethod(object_getClass(b), fetch) : NULL;
    const char* types = method ? method_getTypeEncoding(method) : NULL;
    if (!bID || !types || strcmp(types, "v24@0:8@?16") != 0) {
        gBCountNote = b ? @"X has no such request here" : @"no B";
        return;
    }
    gBCountAsked = CFAbsoluteTimeGetCurrent();
    gBCountAsks++;
    NSDate* asked = [NSDate date];
    void (^completion)(id, id) = ^(id ntab, __unused id xchat) {
        if (!ntab) {
            dispatch_async(dispatch_get_main_queue(), ^{
                gBCountNote = @"the last request got no answer";
            });
            return;
        }
        UNTakeBCount(bID, ntab, asked, why);
    };
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(b, fetch, completion);
    } @catch (NSException* exception) {
        gBCountNote = [NSString stringWithFormat:@"asking threw %@", exception.name];
    }
}

%group UnifiedBServerCount

%hook TFNTwitterAccount

- (void)_applyRemoteBadgeCountsWithNtab:(id)ntab dm:(id)dm xchat:(id)xchat grokBot:(id)grokBot total:(id)total date:(id)date {
    %orig;
    if (!ntab) return;
    @try {
        UNTakeBCount(UNAccountID(self), ntab, [date isKindOfClass:[NSDate class]] ? date : [NSDate date], @"X's own update");
    } @catch (__unused NSException* exception) {
    }
}

%end

%end

// B's notifications were really looked at (B's screen on screen in A's tab):
// once per new top row. X's own B screen is what tells X they were seen (its
// own T1URTViewController for B: markAsViewedHelper / lastSeenCursorUpdater);
// nothing is sent from here. The dock's B number is hidden locally until X's
// list gives a different one (NFBUnifiedNotificationsBadgeOverride).
static void UNEvaluateSeen(void) {
    if (!gBLiveTop || !UNLiveValid() || !UNLiveOnTop()) return;
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    UNEnsurePair();
    if ([gBLiveTop isEqualToString:gBSeenSignature]) return;
    gBSeenSignature = gBLiveTop;
    gBSeenBatches++;
    NSNumber* stored = UNBServerCount(gBLiveOwner) ?: UNDockStored(gBLiveOwner);
    gBSeenAt = [NSDate date];
    [[NSUserDefaults standardUserDefaults] setObject:@{@"id" : gBLiveOwner, @"base" : stored ?: @(-1)} forKey:kNotifSeenKey];
    UNLog([NSString stringWithFormat:@"B seen on screen (batch %lu, top %@); dock's B number %@ hidden locally",
                                     (unsigned long)gBSeenBatches, gBLiveTop, stored ?: @"(none)"]);
    UNUpdateBadgesSoon();
}

// The tweets in B's list (their own IDs and the ones they show): opened from
// B's screen they are B's, and A's records of them are kept from being written
// (UnifiedScribeGuard.x).
static void UNNoteBStatuses(NSArray* sections) {
    UNEnsurePair();
    if (!gBNotifStatusIDs) gBNotifStatusIDs = [NSMutableSet set];
    for (id section in sections) {
        if (![section isKindOfClass:[NSArray class]]) continue;
        for (id item in section) {
            id model = unwrapDataViewItem(item);
            if (!UNIsStatusModel(model)) continue;
            long long statusID = UNNumber(model, @"statusID");
            if (statusID > 0) [gBNotifStatusIDs addObject:@(statusID)];
            long long shown = UNNumber(UNGetter(model, @"representedStatus"), @"statusID");
            if (shown > 0) [gBNotifStatusIDs addObject:@(shown)];
        }
    }
    id b = UNBAccount();
    if (b && gBNotifStatusIDs.count) NFBUnifiedGuardNote([gBNotifStatusIDs copy], b);
}

// The switch could not be honoured: back to A, so it never says B over A's list.
static void UNFilterFailed(NSString* why) {
    [[NSUserDefaults standardUserDefaults] setObject:@"a" forKey:kNotifFilterKey];
    UNLog([NSString stringWithFormat:@"switch back to A (%@)", why]);
    UNRefreshFilter();
    NFBShowNotice(@"B 계정 알림을 열지 못했어요");
}

static void UNShowLive(UIViewController* parent) {
    if (gBLive || !parent || !parent.isViewLoaded) return;
    id b = UNBAccount();
    UIViewController* controller = UNMakeBScreen(b);
    if (!controller) {
        UNFilterFailed(@"B screen not made");
        return;
    }
    if (gBNotifController) UNTearDown(@"B shown on screen");
    NFBNotifBHost* host = [[NFBNotifBHost alloc] initWithFrame:parent.view.bounds];
    host.backgroundColor = parent.view.backgroundColor ?: [UIColor systemBackgroundColor];
    host.clipsToBounds = YES;
    // B's colour along the top: this list is B's.
    UIView* line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(host.bounds), 2)];
    line.backgroundColor = NFBUnifiedBColor();
    line.tag = kFilterTag + 1;
    line.userInteractionEnabled = NO;
    [host addSubview:line];
    // 7.3.199: the halves. A's half is a second notifications screen of X's
    // own made for A (the account in use), so everything in it is A's.
    BOOL split = UNSplitOn();
    UIViewController* aScreen = nil;
    if (split) {
        aScreen = UNMakeBScreen(UNCurrentAccount());
        if (!aScreen) {
            gSplitNote = @"A's screen not made";
            UNLog(@"split: A's screen not made; nothing shown");
            NFBShowNotice(@"반반 보기를 열지 못했어요");
            return;
        }
    }
    gBLive = controller;
    gALive = aScreen;
    gLiveSplit = split;
    gBLiveHost = host;
    gBLiveParent = parent;
    gBLiveOwner = UNAccountID(b);
    gBLiveUpdates = 0;
    gBLiveTop = nil;
    @try {
        [parent.view addSubview:host];
        if (split) {
            NSArray<UIViewController*>* screens = @[ aScreen, controller ];
            for (NSUInteger i = 0; i < 2; i++) {
                UIView* pane = [[UIView alloc] initWithFrame:CGRectZero];
                pane.clipsToBounds = YES;
                pane.backgroundColor = host.backgroundColor;
                UIView* wrap = [[UIView alloc] initWithFrame:CGRectZero];
                wrap.tag = kSplitWrapTag;
                wrap.backgroundColor = host.backgroundColor;
                [pane addSubview:wrap];
                [host insertSubview:pane belowSubview:line];
                [parent addChildViewController:screens[i]];
                screens[i].view.autoresizingMask = UIViewAutoresizingNone;
                [wrap addSubview:screens[i].view];
                if (i == 0) gAPane = pane;
                else gBPane = pane;
            }
            UIView* divider = [[UIView alloc] initWithFrame:CGRectZero];
            divider.tag = kSplitDividerTag;
            divider.backgroundColor = [UIColor separatorColor];
            divider.userInteractionEnabled = NO;
            [host insertSubview:divider belowSubview:line];
            UNLayoutLive();
            [aScreen didMoveToParentViewController:parent];
            [controller didMoveToParentViewController:parent];
        } else {
            [parent addChildViewController:controller];
            controller.view.frame = host.bounds;
            controller.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [host insertSubview:controller.view belowSubview:line];
            UNLayoutLive();
            [controller didMoveToParentViewController:parent];
        }
    } @catch (NSException* exception) {
        UNRemoveLive([NSString stringWithFormat:@"showing threw %@", exception.name]);
        UNFilterFailed(@"showing threw");
        return;
    }
    UNLog(split ? @"A | B halves shown on screen" : @"B screen shown on screen (switch on B)");
    // 7.3.197: B's tab controller is made as B's screen loads: the tabs are
    // placed again once it has had a moment.
    for (NSNumber* delay in @[ @0.3, @1.0, @2.5 ]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try {
                if (gBLive == controller) UNLayoutLive();
            } @catch (__unused NSException* exception) {
            }
        });
    }
}

// Brings B's screen in line with the switch: shown over A's notifications
// screen `parent` while it says B and unified is on, gone otherwise.
static void UNSyncLive(UIViewController* parent) {
    if (gBLive && (!UNLiveValid() || (parent && gBLiveParent != parent))) UNRemoveLive(@"switch, pair or screen changed");
    if (!gBLive && parent && UNActive() && (UNFilterIsB() || UNSplitOn())) UNShowLive(parent);
}

// An account's picture, the way the other Unified files find it: the file the
// dock keeps (Application Support/NFBAccountAvatars/<id>.img), else a picture
// of that user on screen, else a letter in a circle.
static UIImage* UNAccountPicture(id account, NSString* letter, UIColor* color) {
    static NSCache<NSString*, UIImage*>* cache;
    if (!cache) cache = [NSCache new];
    NSString* userID = UNAccountID(account) ?: letter;
    UIImage* image = [cache objectForKey:userID];
    if (image) return image;
    NSURL* base = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSString* path = [[base URLByAppendingPathComponent:@"NFBAccountAvatars"]
                         URLByAppendingPathComponent:[userID stringByAppendingString:@".img"]].path;
    NSData* data = path ? [NSData dataWithContentsOfFile:path] : nil;
    __block UIImage* found = data.length ? [UIImage imageWithData:data] : nil;
    if (!found) {
        NSString* wanted = [@"TUIAvatarImageView." stringByAppendingString:userID];
        for (UIScene* scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow* window in ((UIWindowScene*)scene).windows) {
                EnumerateSubviewsRecursively(window, ^(UIView* view) {
                    if (!found && [view.accessibilityIdentifier isEqualToString:wanted] &&
                        [view isKindOfClass:[UIImageView class]] && ((UIImageView*)view).image) {
                        found = ((UIImageView*)view).image;
                    }
                });
            }
        }
    }
    if (found) {
        [cache setObject:found forKey:userID];
        return found;
    }
    UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(28, 28)];
    return [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext* context) {
        [color setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 28, 28)] fill];
        NSDictionary* attributes = @{
            NSFontAttributeName : [UIFont systemFontOfSize:15 weight:UIFontWeightHeavy],
            NSForegroundColorAttributeName : UIColor.whiteColor
        };
        CGSize size = [letter sizeWithAttributes:attributes];
        [letter drawAtPoint:CGPointMake((28 - size.width) / 2, (28 - size.height) / 2) withAttributes:attributes];
    }];
}

// "@handle" of an account, or nil.
static NSString* UNHandle(id account) {
    id user = UNGetter(account, @"user");
    for (id source in @[ account ?: [NSNull null], user ?: [NSNull null] ]) {
        if (source == [NSNull null]) continue;
        for (NSString* name in @[ @"username", @"screenName", @"displayUsername" ]) {
            id value = UNGetter(source, name);
            if ([value isKindOfClass:[NSString class]] && [value length]) {
                return [value hasPrefix:@"@"] ? value : [@"@" stringByAppendingString:value];
            }
        }
    }
    return nil;
}

// Liquid Glass when the app has it on (iOS 26), a thin blur otherwise.
static UIVisualEffect* UNHighlightEffect(void) {
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (NFBLiquidGlassEnabled() && glassClass) {
        id effect = [[glassClass alloc] init];
        if ([effect isKindOfClass:[UIVisualEffect class]]) return effect;
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
}

static const CGFloat kFilterWidth = 104;
// The picture not in use is only dimmed (7.3.152: both pictures are always the
// same size; it was also shrunk to 0.9 before).
static const CGFloat kUnselectedScale = 1.0;
static const CGFloat kUnselectedAlpha = 0.6;
// At the avatar button our item is at least this much bigger than the picture, every side.
static const CGFloat kAvatarGlassPad = 4.0;
static const CGFloat kFilterHeight = 44;

// The A | B switch (7.3.151, second look): A's picture on the left, B's on the
// right (B's with its colour ring), a glass highlight behind the one in use
// that springs to the other on a tap, as the composer's account switch does.
// No text; each side is a 52x44 button.
static NSString* gBadgeColorSource = @"-";
static const NSInteger kBadgeOursTag = 0x4E464B;  // "NFK": a badge of ours (never read as X's)

// The badges' colour: the app's theme colour, from the helper the rest of the
// tweak uses (CurrentAccentColor(), HookHelpers.m: the tweak's own pick, a
// custom colour, or X's colour option), which is also what Theme.x feeds X's
// palette and so X's tab bar badge. With no theme picked at all, the key
// window's tint.
static UIColor* UNBadgeColor(void) {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    UIColor* color = nil;
    if ([defaults objectForKey:@"bh_color_theme_selectedColor"] || [defaults objectForKey:@"T1ColorSettingsPrimaryColorOptionKey"]) {
        @try {
            color = CurrentAccentColor();
            gBadgeColorSource = @"theme (CurrentAccentColor)";
        } @catch (__unused NSException* exception) {
            color = nil;
        }
    }
    if (!color) {
        color = UNKeyWindow().tintColor;
        gBadgeColorSource = color ? @"key window tint" : @"system blue";
    }
    return color ?: [UIColor systemBlueColor];
}

// White or black, whichever reads on that colour (relative luminance).
static UIColor* UNInkOn(UIColor* color) {
    CGFloat red = 0, green = 0, blue = 0, alpha = 0;
    UIColor* resolved = [color resolvedColorWithTraitCollection:UITraitCollection.currentTraitCollection];
    if (![resolved getRed:&red green:&green blue:&blue alpha:&alpha]) return [UIColor whiteColor];
    CGFloat (^linear)(CGFloat) = ^CGFloat(CGFloat channel) {
        return channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4);
    };
    CGFloat luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue);
    return luminance > 0.5 ? [UIColor blackColor] : [UIColor whiteColor];
}

// MARK: - The badge itself: X's own
//
// X's badge is TFNBadgeView (XServiceLibraries dump, 12.44: -initWithFrame:,
// count, overflowLimit, badgeColor, textColor, font, minimumBadgeHeight,
// borderWidth, borderColor, layoutStyle, hideWhenNotInUse, -sizeThatFits:), a
// plain view. Ours are instances of that class, so the number, its cap and
// the shape are X's own code. Each update they are set up from a TFNBadgeView
// found in the tab bar area of the key window (the notifications icon's badge
// is one, when X draws it with this class), so colour, font and border are
// what is on screen there; the last style read is kept. With none to read,
// the theme colour above is used. Only when the class is missing is a pill of
// our own drawn.

static NSDictionary<NSString*, id>* gXBadgeStyle;  // read off the tab bar's badge
static CFAbsoluteTime gXBadgeStyleAt;
static NSString* gBadgeStylePath = @"-";

static double UNDouble(id object, NSString* name, double fallback) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return fallback;
    @try {
        const char* type = [object methodSignatureForSelector:selector].methodReturnType;
        if (type[0] == 'd') return ((double (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException* exception) {
    }
    return fallback;
}

static void UNSetObject(id object, NSString* name, id value) {
    SEL selector = NSSelectorFromString(name);
    if (object && value && [object respondsToSelector:selector]) ((void (*)(id, SEL, id))objc_msgSend)(object, selector, value);
}

static void UNSetDouble(id object, NSString* name, double value) {
    SEL selector = NSSelectorFromString(name);
    if (object && [object respondsToSelector:selector]) ((void (*)(id, SEL, double))objc_msgSend)(object, selector, value);
}

// The style of a TFNBadgeView in the tab bar area, at most every 5s.
static void UNMeasureTabBadge(void) {
    if (CFAbsoluteTimeGetCurrent() - gXBadgeStyleAt < 5) return;
    gXBadgeStyleAt = CFAbsoluteTimeGetCurrent();
    Class badgeClass = objc_getClass("TFNBadgeView");
    UIWindow* window = UNKeyWindow();
    if (!badgeClass || !window) return;
    CGFloat bottomEdge = CGRectGetHeight(window.bounds) - 160;
    NSMutableArray<UIView*>* queue = [NSMutableArray arrayWithObject:window];
    NSUInteger visited = 0;
    UIView* found = nil;
    while (queue.count > 0 && visited < 6000 && !found) {
        UIView* view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if (view.tag == kBadgeOursTag) continue;
        if ([view isKindOfClass:badgeClass] && view.window &&
            CGRectGetMinY([window convertRect:view.bounds fromView:view]) > bottomEdge) {
            found = view;
            break;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    if (!found) return;
    NSMutableDictionary<NSString*, id>* style = [NSMutableDictionary dictionary];
    for (NSString* name in @[ @"badgeColor", @"textColor", @"font", @"overflowLimit", @"borderColor" ]) {
        id value = UNGetter(found, name);
        if (value) style[name] = value;
    }
    style[@"minimumBadgeHeight"] = @(UNDouble(found, @"minimumBadgeHeight", 0));
    style[@"borderWidth"] = @(UNDouble(found, @"borderWidth", 0));
    style[@"layoutStyle"] = @(UNNumber(found, @"layoutStyle"));
    gXBadgeStyle = style;
}

// An unread-notifications badge for an account's picture: X's TFNBadgeView,
// or a pill of our own when that class is not there. Hidden until it has a count.
static UIView* UNMakeBadge(void) {
    Class badgeClass = objc_getClass("TFNBadgeView");
    UIView* made = nil;
    if (badgeClass && [badgeClass instancesRespondToSelector:@selector(initWithFrame:)] &&
        [badgeClass instancesRespondToSelector:NSSelectorFromString(@"setCount:")]) {
        @try {
            made = [[badgeClass alloc] initWithFrame:CGRectMake(0, 0, 16, 16)];
        } @catch (__unused NSException* exception) {
            made = nil;
        }
        if (![made isKindOfClass:[UIView class]]) made = nil;
    }
    if (!made) {
        UILabel* pill = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 16, 16)];
        pill.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightBold];
        pill.textAlignment = NSTextAlignmentCenter;
        pill.layer.cornerRadius = 8;
        pill.clipsToBounds = YES;
        made = pill;
    }
    made.tag = kBadgeOursTag;
    made.userInteractionEnabled = NO;
    made.isAccessibilityElement = NO;
    made.hidden = YES;
    return made;
}

// `rightEdge`, `top`: where the badge's top right corner goes in its superview.
static void UNSetBadge(UIView* badge, NSInteger count, CGFloat rightEdge, CGFloat top) {
    if (!badge) return;
    if (count <= 0) {
        if (!badge.hidden) badge.hidden = YES;
        return;
    }
    Class badgeClass = objc_getClass("TFNBadgeView");
    if (badgeClass && [badge isKindOfClass:badgeClass]) {
        UNMeasureTabBadge();
        NSDictionary<NSString*, id>* style = gXBadgeStyle;
        if (style) {
            gBadgeStylePath = @"X's class TFNBadgeView, measured from tab bar";
            UNSetObject(badge, @"setBadgeColor:", style[@"badgeColor"]);
            UNSetObject(badge, @"setTextColor:", style[@"textColor"]);
            UNSetObject(badge, @"setFont:", style[@"font"]);
            UNSetObject(badge, @"setOverflowLimit:", style[@"overflowLimit"]);
            UNSetObject(badge, @"setBorderColor:", style[@"borderColor"]);
            UNSetDouble(badge, @"setMinimumBadgeHeight:", [style[@"minimumBadgeHeight"] doubleValue]);
            UNSetDouble(badge, @"setBorderWidth:", [style[@"borderWidth"] doubleValue]);
            SEL layoutStyle = NSSelectorFromString(@"setLayoutStyle:");
            if ([badge respondsToSelector:layoutStyle]) {
                ((void (*)(id, SEL, long long))objc_msgSend)(badge, layoutStyle, [style[@"layoutStyle"] longLongValue]);
            }
        } else {
            // No badge of X's on screen to read: X's class in the theme colour.
            gBadgeStylePath = @"X's class TFNBadgeView, theme fallback";
            UIColor* fill = UNBadgeColor();
            UNSetObject(badge, @"setBadgeColor:", fill);
            UNSetObject(badge, @"setTextColor:", UNInkOn(fill));
        }
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(badge, NSSelectorFromString(@"setCount:"), (NSUInteger)count);
        CGSize size = [badge sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        if (!(size.width >= 4 && size.width < 200 && size.height >= 4 && size.height < 200)) size = CGSizeMake(16, 16);
        // Its own size; scaled down, in proportion, only as far as the 36pt item needs.
        CGFloat scale = MIN(1.0, MIN(18.0 / size.height, 30.0 / size.width));
        badge.transform = CGAffineTransformIdentity;
        badge.bounds = CGRectMake(0, 0, size.width, size.height);
        badge.center = CGPointMake(rightEdge - size.width * scale / 2, top + size.height * scale / 2);
        badge.transform = CGAffineTransformMakeScale(scale, scale);
        if (badge.hidden) badge.hidden = NO;
        return;
    }
    if (![badge isKindOfClass:[UILabel class]]) return;
    gBadgeStylePath = @"theme fallback (own pill, TFNBadgeView not there)";
    UILabel* pill = (UILabel*)badge;
    NSString* text = count > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)count];
    if (![pill.text isEqualToString:text]) pill.text = text;
    UIColor* fill = UNBadgeColor();
    if (![pill.backgroundColor isEqual:fill]) {
        pill.backgroundColor = fill;
        pill.textColor = UNInkOn(fill);
    }
    CGFloat width = MAX(16, ceil([text sizeWithAttributes:@{NSFontAttributeName : pill.font}].width) + 8);
    CGRect frame = CGRectMake(rightEdge - width, top, width, 16);
    if (!CGRectEqualToRect(pill.frame, frame)) pill.frame = frame;
    if (pill.hidden) pill.hidden = NO;
}

static void UNSwitchTo(BOOL toB, NSString* from);

@interface NFBNotifFilterView : UIView
- (void)setCountA:(NSInteger)countA countB:(NSInteger)countB;
- (void)refresh;
- (void)place;
- (void)tapped:(UIButton*)button;
@end

@implementation NFBNotifFilterView {
    UIVisualEffectView* _highlight;
    NSArray<UIButton*>* _sides;
    NSArray<UIImageView*>* _pictures;
    NSArray<UIView*>* _badges;
}

- (void)setCountA:(NSInteger)countA countB:(NSInteger)countB {
    UNSetBadge(_badges[0], countA, kFilterWidth / 2 - 4, 2);
    UNSetBadge(_badges[1], countB, kFilterWidth / 2 - 4, 2);
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:CGRectMake(0, 0, kFilterWidth, kFilterHeight)];
    if (self) {
        self.tag = kFilterTag;
        _highlight = [[UIVisualEffectView alloc] initWithEffect:UNHighlightEffect()];
        _highlight.userInteractionEnabled = NO;
        _highlight.clipsToBounds = YES;
        _highlight.bounds = CGRectMake(0, 0, 38, 38);
        _highlight.layer.cornerRadius = 19;
        if ([_highlight.effect isKindOfClass:[UIBlurEffect class]]) {
            // No glass: a tinted capsule over the blur.
            _highlight.contentView.backgroundColor = [UIColor tertiarySystemFillColor];
        }
        [self addSubview:_highlight];
        NSMutableArray<UIButton*>* sides = [NSMutableArray array];
        NSMutableArray<UIImageView*>* pictures = [NSMutableArray array];
        for (NSInteger i = 0; i < 2; i++) {
            UIButton* side = [UIButton buttonWithType:UIButtonTypeCustom];
            side.tag = i + 1;
            side.frame = CGRectMake(kFilterWidth / 2 * i, 0, kFilterWidth / 2, kFilterHeight);
            [side addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
            UIImageView* picture = [[UIImageView alloc] initWithFrame:CGRectMake((kFilterWidth / 2 - 28) / 2, (kFilterHeight - 28) / 2, 28, 28)];
            picture.contentMode = UIViewContentModeScaleAspectFill;
            picture.clipsToBounds = YES;
            picture.layer.cornerRadius = 14;
            picture.userInteractionEnabled = NO;
            [side addSubview:picture];
            [self addSubview:side];
            [sides addObject:side];
            [pictures addObject:picture];
        }
        _sides = sides;
        _pictures = pictures;
        NSMutableArray<UIView*>* badges = [NSMutableArray array];
        for (UIButton* side in sides) {
            UIView* badge = UNMakeBadge();
            [side addSubview:badge];
            [badges addObject:badge];
        }
        _badges = badges;
        [self refresh];
    }
    return self;
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(kFilterWidth, kFilterHeight);
}

- (CGSize)sizeThatFits:(CGSize)size {
    return CGSizeMake(kFilterWidth, kFilterHeight);
}

// Where the highlight sits and which picture is the one in use.
- (void)place {
    BOOL onB = UNFilterIsB();
    _highlight.center = CGPointMake(kFilterWidth / 4 * (onB ? 3 : 1), kFilterHeight / 2);
    for (NSInteger i = 0; i < 2; i++) {
        BOOL selected = (i == 1) == onB;
        _pictures[i].alpha = selected ? 1.0 : kUnselectedAlpha;
        _pictures[i].transform = selected ? CGAffineTransformIdentity
                                          : CGAffineTransformMakeScale(kUnselectedScale, kUnselectedScale);
        _sides[i].accessibilityTraits = selected ? (UIAccessibilityTraitButton | UIAccessibilityTraitSelected) : UIAccessibilityTraitButton;
    }
}

- (void)refresh {
    id a = UNCurrentAccount();
    id b = UNBAccount();
    UIColor* bColor = NFBUnifiedBColor();
    _pictures[0].image = UNAccountPicture(a, @"A", [UIColor colorWithRed:0.47 green:0.34 blue:1 alpha:1]);
    _pictures[1].image = UNAccountPicture(b, @"B", bColor);
    _pictures[1].layer.borderWidth = 1.5;
    _pictures[1].layer.borderColor = bColor.CGColor;
    _sides[0].accessibilityLabel = [NSString stringWithFormat:@"%@ 알림", UNHandle(a) ?: @"A"];
    _sides[1].accessibilityLabel = [NSString stringWithFormat:@"%@ 알림", UNHandle(b) ?: @"B"];
    [self place];
}

- (void)tapped:(UIButton*)button {
    UNSwitchTo(!UNFilterIsB(), button.tag == 2 ? @"B side" : @"A side");
}

@end

// MARK: - The switch at the avatar button (7.3.151, third place)
//
// The notifications tab's own avatar button (X 12.44:
// _TtC11TwitterDash26TabRootAvatarBarButtonItem, a UIBarButtonItem in the tab
// root's navigationItem.leftBarButtonItems) stays X's and is A's side. B's
// picture is a bar button item of ours put right after it, so nothing of X's
// is moved or resized and B's picture has real bounds of its own. The glass
// highlight is one view behind each picture (X's avatar container gets a
// non-interactive one at the back); on a switch one fades and shrinks towards
// the other while the other grows. A tap anywhere on the pair, either picture,
// toggles the list between A and B; on this one button, while unified is
// active, X's own tap (-didTapAvatar, the account list) is replaced by that.
// X's long press and the swipe that opens the sidebar are left alone.

static const NSInteger kAvatarHighlightTag = 0x4E4649;  // "NFI", in X's avatar container
static const void* kUNHidBadgeKey = &kUNHidBadgeKey;    // on X's own badge view while ours is shown
static UIBarButtonItem* gBBarItem;                      // ours, next to X's avatar item
static __weak UIBarButtonItem* gAAvatarItem;            // X's, of the notifications tab only
static __weak UIViewController* gAvatarHolder;          // whose navigationItem holds both
static BOOL gAvatarBarFailed;
static __weak UIView* gBSideBadge;  // B's badge, in our bar item
static __weak UIView* gASideBadge;  // A's badge, in X's avatar container

@interface NFBNotifAvatarTarget : NSObject
+ (instancetype)shared;
- (void)tappedB:(UIButton*)button;
@end

// X's avatar picture inside its button (DashAvatarImageView : TUIAvatarImageView),
// however deep it sits.
static UIView* UNAvatarInDepth(UIView* view, NSInteger depth) {
    Class avatarClass = objc_getClass("TUIAvatarImageView");
    if (!avatarClass || depth > 4) return nil;
    for (UIView* sub in view.subviews) {
        if ([sub isKindOfClass:avatarClass]) return sub;
        UIView* found = UNAvatarInDepth(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UIView* UNAvatarIn(UIView* container) {
    return UNAvatarInDepth(container, 0);
}

// Where X's avatar picture is drawn, in its button's coordinates (a scale on
// it counts); CGRectNull when it cannot be read.
static CGRect UNAvatarRectIn(UIView* container) {
    UIView* avatar = UNAvatarIn(container);
    if (!avatar) return CGRectNull;
    CGRect rect = [avatar convertRect:avatar.bounds toView:container];
    CGFloat size = MIN(CGRectGetWidth(rect), CGRectGetHeight(rect));
    if (size < 16 || size > 64) return CGRectNull;
    return rect;
}

// X's avatar button view of the notifications tab, only if it is that class.
static UIView* UNAvatarContainer(void) {
    UIBarButtonItem* item = gAAvatarItem;
    UIView* container = item.customView;
    return [NSStringFromClass([container class]) containsString:@"TabRootAvatarContainerView"] ? container : nil;
}

// Which picture is the one in use. Both keep their size and their glass
// circle; the one not being looked at is only dimmed.
static void UNApplyAvatarState(void) {
    UIBarButtonItem* ours = gBBarItem;
    if (!ours) return;
    BOOL onB = UNFilterIsB();
    UIView* side = ours.customView;
    UIView* bPicture = [side viewWithTag:2];
    bPicture.alpha = onB ? 1.0 : kUnselectedAlpha;
    side.accessibilityTraits = onB ? (UIAccessibilityTraitButton | UIAccessibilityTraitSelected) : UIAccessibilityTraitButton;
    // X's avatar keeps its frame; only dimmed while B is the one in use.
    UIView* container = UNAvatarContainer();
    UNAvatarIn(container).alpha = onB ? kUnselectedAlpha : 1.0;
    // The glass circle is behind the one in use only.
    UIView* bGlass = [side viewWithTag:1];
    UIView* aGlass = nil;
    for (UIView* sub in container.subviews) {
        if (sub.tag == kAvatarHighlightTag) aGlass = sub;
    }
    bGlass.alpha = onB ? 1.0 : 0.0;
    bGlass.transform = onB ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.6, 0.6);
    aGlass.alpha = onB ? 0.0 : 1.0;
    aGlass.transform = onB ? CGAffineTransformMakeScale(0.6, 0.6) : CGAffineTransformIdentity;
}

static CGFloat gBPictureSize = 28;
static NSLayoutConstraint* gBSideWidth;
static NSLayoutConstraint* gBSideHeight;

// 7.3.152: B's picture takes exactly the size X's own A picture is drawn at
// in that bar (28 until it can be read).
// 7.3.154 (device feedback on 7.3.152): X's bar draws no platter round its own
// avatar item, so only B had glass, and it was out of shape. Back to a glass
// circle of ours behind the picture in use, a little bigger than the picture
// and round; the bar's platter round our item is switched off
// (hidesSharedBackground, our own item only). The pictures stay one size.
static void UNSizeBPicture(void) {
    UIBarButtonItem* ours = gBBarItem;
    UIView* side = ours.customView;
    UIView* picture = [side viewWithTag:2];
    if (!picture) return;
    UIView* container = UNAvatarContainer();
    CGRect aRect = UNAvatarRectIn(container);
    CGFloat size = CGRectIsNull(aRect) ? 28 : round(MIN(CGRectGetWidth(aRect), CGRectGetHeight(aRect)) * 2) / 2;
    gBPictureSize = size;
    CGFloat box = size + 2 * kAvatarGlassPad;
    if (gBSideWidth.constant != box) gBSideWidth.constant = box;
    if (gBSideHeight.constant != box) gBSideHeight.constant = box;
    if (!side.superview) side.frame = CGRectMake(0, 0, box, box);
    if (CGRectGetWidth(picture.bounds) != size) picture.bounds = CGRectMake(0, 0, size, size);
    CGPoint middle = CGPointMake(CGRectGetMidX(side.bounds), CGRectGetMidY(side.bounds));
    if (!CGPointEqualToPoint(picture.center, middle)) picture.center = middle;
    if (picture.layer.cornerRadius != size / 2) picture.layer.cornerRadius = size / 2;
    // The glass circles: bounds and centre only (their transform is the selection's).
    UIView* bGlass = [side viewWithTag:1];
    if (CGRectGetWidth(bGlass.bounds) != box) bGlass.bounds = CGRectMake(0, 0, box, box);
    if (!CGPointEqualToPoint(bGlass.center, middle)) bGlass.center = middle;
    if (bGlass.layer.cornerRadius != box / 2) bGlass.layer.cornerRadius = box / 2;
    UIView* aGlass = nil;
    for (UIView* sub in container.subviews) {
        if (sub.tag == kAvatarHighlightTag) aGlass = sub;
    }
    if (aGlass) {
        CGFloat diameter = box;
        // Round inside the button when the button cuts its content at its edge.
        if (container.clipsToBounds) diameter = MIN(diameter, MIN(CGRectGetWidth(container.bounds), CGRectGetHeight(container.bounds)));
        CGPoint aMiddle = CGRectIsNull(aRect) ? CGPointMake(CGRectGetMidX(container.bounds), CGRectGetMidY(container.bounds))
                                              : CGPointMake(CGRectGetMidX(aRect), CGRectGetMidY(aRect));
        if (CGRectGetWidth(aGlass.bounds) != diameter) aGlass.bounds = CGRectMake(0, 0, diameter, diameter);
        if (!CGPointEqualToPoint(aGlass.center, aMiddle)) aGlass.center = aMiddle;
        if (aGlass.layer.cornerRadius != diameter / 2) aGlass.layer.cornerRadius = diameter / 2;
    }
}

static void UNRemoveAvatarSwitch(void) {
    UIBarButtonItem* ours = gBBarItem;
    UIViewController* holder = gAvatarHolder;
    UIView* container = UNAvatarContainer();
    gBSideWidth = nil;
    gBSideHeight = nil;
    if (ours && holder) {
        void (^drop)(void) = ^{
            NSMutableArray<UIBarButtonItem*>* items = [holder.navigationItem.leftBarButtonItems mutableCopy];
            if ([items containsObject:ours]) {
                [items removeObject:ours];
                holder.navigationItem.leftBarButtonItems = items;
            }
        };
        UIView* side = ours.customView;
        if (side.window) {
            side.userInteractionEnabled = NO;
            [UIView animateWithDuration:0.2
                             animations:^{
                                 side.alpha = 0.0;
                             }
                             completion:^(__unused BOOL finished) {
                                 drop();
                             }];
        } else {
            drop();
        }
    }
    for (UIView* sub in [container.subviews copy]) {
        if (sub.tag == kAvatarHighlightTag || sub.tag == kBadgeOursTag) {
            [sub removeFromSuperview];
        } else if (objc_getAssociatedObject(sub, kUNHidBadgeKey)) {
            // X's own badge, as X left it (only our alpha is undone).
            sub.alpha = 1.0;
            objc_setAssociatedObject(sub, kUNHidBadgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    UIView* avatar = UNAvatarIn(container);
    if (avatar && avatar.alpha < 1.0) {
        [UIView animateWithDuration:0.25
                         animations:^{
                             avatar.alpha = 1.0;
                         }];
    }
    gBBarItem = nil;
    gAAvatarItem = nil;
    gAvatarHolder = nil;
}

// X's avatar bar item of the notifications tab: in the leftBarButtonItems of
// A's notifications screen or of the root of its navigation stack, and only
// when that root is (or holds) A's notifications screen. nil when it cannot
// be told (then no control goes there).
static UIBarButtonItem* UNFindAvatarItem(UIViewController* parent, UIViewController** outHolder) {
    Class itemClass = objc_getClass("_TtC11TwitterDash26TabRootAvatarBarButtonItem");
    UIViewController* root = parent.navigationController.viewControllers.firstObject;
    if (!itemClass || !root || !UNIsInside(parent, root)) return nil;
    for (UIViewController* holder in @[ parent, root ]) {
        for (UIBarButtonItem* item in holder.navigationItem.leftBarButtonItems) {
            if ([item isKindOfClass:itemClass]) {
                if (outHolder) *outHolder = holder;
                return item;
            }
        }
    }
    return nil;
}

static BOOL UNInstallAvatarSwitch(UIViewController* parent) {
    UIViewController* holder = nil;
    UIBarButtonItem* avatarItem = UNFindAvatarItem(parent, &holder);
    if (!avatarItem || !holder) return NO;
    if (gBBarItem && (gAvatarHolder != holder || gAAvatarItem != avatarItem)) UNRemoveAvatarSwitch();
    UIBarButtonItem* ours = gBBarItem;
    if (!ours) {
        UIButton* side = [UIButton buttonWithType:UIButtonTypeCustom];
        side.frame = CGRectMake(0, 0, 36, 36);
        gBSideWidth = [side.widthAnchor constraintEqualToConstant:36];
        gBSideHeight = [side.heightAnchor constraintEqualToConstant:36];
        gBSideWidth.active = YES;
        gBSideHeight.active = YES;
        UIVisualEffectView* glass = [[UIVisualEffectView alloc] initWithEffect:UNHighlightEffect()];
        glass.tag = 1;
        glass.frame = side.bounds;
        glass.layer.cornerRadius = 18;
        glass.clipsToBounds = YES;
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                 UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        if ([glass.effect isKindOfClass:[UIBlurEffect class]]) glass.contentView.backgroundColor = [UIColor tertiarySystemFillColor];
        [side addSubview:glass];
        UIImageView* picture = [[UIImageView alloc] initWithFrame:CGRectMake(4, 4, 28, 28)];
        picture.tag = 2;
        picture.contentMode = UIViewContentModeScaleAspectFill;
        picture.clipsToBounds = YES;
        picture.layer.cornerRadius = 14;
        picture.layer.borderWidth = 1.5;
        picture.userInteractionEnabled = NO;
        picture.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                   UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        [side addSubview:picture];
        UIView* badge = UNMakeBadge();
        [side addSubview:badge];
        gBSideBadge = badge;
        [side addTarget:[NFBNotifAvatarTarget shared] action:@selector(tappedB:) forControlEvents:UIControlEventTouchUpInside];
        ours = [[UIBarButtonItem alloc] initWithCustomView:side];
        // The bar's own platter round our item is not wanted (ours is the glass).
        SEL hide = NSSelectorFromString(@"setHidesSharedBackground:");
        if ([ours respondsToSelector:hide]) ((void (*)(id, SEL, BOOL))objc_msgSend)(ours, hide, YES);
        gBBarItem = ours;
        side.alpha = 0.0;
        [UIView animateWithDuration:0.2
                         animations:^{
                             side.alpha = 1.0;
                         }];
    }
    UINavigationItem* item = holder.navigationItem;
    if (![item.leftBarButtonItems containsObject:ours]) {
        NSMutableArray<UIBarButtonItem*>* items = [item.leftBarButtonItems mutableCopy] ?: [NSMutableArray array];
        NSUInteger at = [items indexOfObjectIdenticalTo:avatarItem];
        [items insertObject:ours atIndex:at == NSNotFound ? items.count : at + 1];
        item.leftBarButtonItems = items;
    }
    gAAvatarItem = avatarItem;
    gAvatarHolder = holder;
    // A's glass: behind X's avatar, inside X's own button, taking no touch.
    UIView* container = UNAvatarContainer();
    BOOL has = NO;
    for (UIView* sub in container.subviews) {
        if (sub.tag == kAvatarHighlightTag) has = YES;
    }
    if (container && !has) {
        UIVisualEffectView* glass = [[UIVisualEffectView alloc] initWithEffect:UNHighlightEffect()];
        glass.tag = kAvatarHighlightTag;
        glass.frame = container.bounds;
        glass.clipsToBounds = YES;
        glass.userInteractionEnabled = NO;
        if ([glass.effect isKindOfClass:[UIBlurEffect class]]) glass.contentView.backgroundColor = [UIColor tertiarySystemFillColor];
        [container insertSubview:glass atIndex:0];
    }
    UIView* side = ours.customView;
    UIImageView* picture = (UIImageView*)[side viewWithTag:2];
    id b = UNBAccount();
    UIColor* bColor = NFBUnifiedBColor();
    picture.image = UNAccountPicture(b, @"B", bColor);
    picture.layer.borderColor = bColor.CGColor;
    side.accessibilityLabel = [NSString stringWithFormat:@"%@ 알림", UNHandle(b) ?: @"B"];
    UNSizeBPicture();
    UNApplyAvatarState();
    return YES;
}

static void UNRefreshNotifTitle(void);
static void UNRefreshFilter(void) {
    UNRefreshNotifTitle();
    UIView* view = gFilterView;
    if ([view isKindOfClass:[NFBNotifFilterView class]]) [(NFBNotifFilterView*)view refresh];
    UNApplyAvatarState();
    UNUpdateBadgesSoon();
}

// The one way the list is switched, whichever control was tapped.
static void UNSwitchTo(BOOL toB, NSString* from) {
    if (toB == UNFilterIsB()) return;
    [[NSUserDefaults standardUserDefaults] setObject:toB ? @"b" : @"a" forKey:kNotifFilterKey];
    UNLog([NSString stringWithFormat:@"switch: %@ (tap on %@)", toB ? @"B" : @"A", from]);
    NFBHapticSelect();
    // The highlight goes over to the chosen picture.
    [UIView animateWithDuration:0.55
                          delay:0
         usingSpringWithDamping:0.68
          initialSpringVelocity:0.6
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         UIView* view = gFilterView;
                         if ([view isKindOfClass:[NFBNotifFilterView class]]) [(NFBNotifFilterView*)view place];
                         UNApplyAvatarState();
                     }
                     completion:nil];
    // The list follows on the next turn, so the spring starts at once.
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            UNSyncLive(gANotifController);
            UNEvaluateSeen();
        } @catch (NSException* exception) {
            UNLog([NSString stringWithFormat:@"switch threw %@", exception.name]);
        }
        UNRefreshFilter();
    });
}

@implementation NFBNotifAvatarTarget

+ (instancetype)shared {
    static NFBNotifAvatarTarget* target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        target = [NFBNotifAvatarTarget new];
    });
    return target;
}

- (void)tappedB:(__unused UIButton*)button {
    if (!UNActive()) return;
    UNSwitchTo(!UNFilterIsB(), @"B side");
}

@end

// X's avatar button was tapped. YES (and the list toggles instead of X's
// account list) only for the notifications tab's own button, the one our item
// sits next to, while unified is active; every other avatar button, and this
// one at any other time, keeps X's own tap.
static BOOL UNAvatarTapToggles(id item) {
    if (!gBBarItem || !item || item != gAAvatarItem) return NO;
    UIViewController* holder = gAvatarHolder;
    if (!holder || ![holder.navigationItem.leftBarButtonItems containsObject:gBBarItem]) return NO;
    if (!UNActive()) return NO;
    UNSwitchTo(!UNFilterIsB(), @"X avatar");
    return YES;
}

static const void* kUNSavedTitleViewKey = &kUNSavedTitleViewKey;
static __weak UIViewController* gFilterParent;

// Puts back the title view X had before the switch took its place (nil when
// X had none, so X's own title shows again). X's `title` is never changed here.
static void UNRestoreTitle(UIViewController* parent) {
    if (!parent) return;
    UINavigationItem* item = parent.navigationItem;
    id saved = objc_getAssociatedObject(parent, kUNSavedTitleViewKey);
    if (item.titleView && item.titleView.tag == kFilterTag) {
        item.titleView = [saved isKindOfClass:[UIView class]] ? (UIView*)saved : nil;
    }
    objc_setAssociatedObject(parent, kUNSavedTitleViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void UNRemoveFilter(UIViewController* parent) {
    UIView* view = gFilterView;
    UIViewController* holder = gFilterParent;
    UNRestoreTitle(parent);
    if (holder != parent) UNRestoreTitle(holder);
    [view removeFromSuperview];
    gFilterView = nil;
    gFilterParent = nil;
    gFilterPlace = @"not installed";
}

static BOOL gFilterTitleFailed;

// The fallback place: centred at the top of the list area.
static void UNFloatFilter(UIViewController* parent) {
    UIView* current = gFilterView;
    NFBNotifFilterView* filter = [current isKindOfClass:[NFBNotifFilterView class]] ? (NFBNotifFilterView*)current : nil;
    UNRestoreTitle(parent);
    [filter removeFromSuperview];
    if (!filter) filter = [[NFBNotifFilterView alloc] initWithFrame:CGRectZero];
    filter.backgroundColor = [UIColor secondarySystemBackgroundColor];
    filter.layer.cornerRadius = kFilterHeight / 2;
    filter.frame = CGRectMake((CGRectGetWidth(parent.view.bounds) - kFilterWidth) / 2, parent.view.safeAreaInsets.top + 2, kFilterWidth,
                              kFilterHeight);
    filter.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [parent.view addSubview:filter];
    gFilterView = filter;
    gFilterParent = parent;
    gFilterPlace = @"top of list (the navigation bar did not show a title view)";
    [filter refresh];
    UNLayoutLive();
}

// The switch takes the place of the title ("알림") in the navigation bar of A's
// notifications screen while unified is active; what X had there is kept and
// put back by UNRestoreTitle.
static void UNInstallFilter(UIViewController* parent) {
    if (!parent || !parent.isViewLoaded) return;
    UINavigationItem* item = parent.navigationItem;
    if (item.titleView && item.titleView.tag == kFilterTag) {
        gFilterView = item.titleView;
        gFilterParent = parent;
        UNRefreshFilter();
        return;
    }
    UIView* existing = gFilterView;
    if (existing && existing.superview == parent.view) {
        UNRefreshFilter();
        return;
    }
    if (existing || gFilterParent) UNRemoveFilter(gFilterParent);
    if (gFilterTitleFailed) {
        UNFloatFilter(parent);
        return;
    }
    NFBNotifFilterView* filter = [[NFBNotifFilterView alloc] initWithFrame:CGRectZero];
    objc_setAssociatedObject(parent, kUNSavedTitleViewKey, item.titleView ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    item.titleView = filter;
    gFilterView = filter;
    gFilterParent = parent;
    gFilterPlace = @"title view (fallback)";
    UNLog([NSString stringWithFormat:@"switch placed as the title view (X had title \"%@\", title view %@)", item.title ?: @"",
                                     NSStringFromClass([objc_getAssociatedObject(parent, kUNSavedTitleViewKey) class])]);
    __weak UIViewController* weakParent = parent;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController* strongParent = weakParent;
        UIView* shown = gFilterView;
        if (!strongParent || !strongParent.view.window || !gAVisible || shown.window || !UNActive()) return;
        // X's bar did not show the title view (or dropped it): X's title goes
        // back and the switch sits at the top of the list instead.
        gFilterTitleFailed = YES;
        UNLog(@"switch not shown as the title view; placed at the top of the list");
        UNFloatFilter(strongParent);
    });
}

// MARK: - Unread badges on the two pictures

static NSInteger gBadgeA;
static NSInteger gBadgeB;
static NSString* gBadgeASource = @"-";
static NSString* gBadgeBSource = @"-";
static NSString* gXBadgeNote = @"-";

// Notifications only, never DMs; no request is made here. A (the account in use):
// the tab bar's own number as the dock reads it, else the dock's saved one.
// B: 0 once B's rows were seen here, else X's server's number for B, else the
// dock's saved one.
static void UNReadBadgeCounts(void) {
    NSString* aID = UNAccountID(UNCurrentAccount());
    NSInteger live = -1;
    @try {
        live = NFBTabNotificationCount(UNKeyWindow());
    } @catch (__unused NSException* exception) {
    }
    NSNumber* savedA = UNDockStored(aID);
    if (live >= 0) {
        gBadgeA = live;
        gBadgeASource = @"tab bar";
    } else {
        gBadgeA = savedA ? savedA.integerValue : 0;
        gBadgeASource = savedA ? @"dock saved" : @"none";
    }
    id b = UNBAccount();
    NSNumber* savedB = UNDockStored(UNAccountID(b));
    NSInteger known = b ? NFBUnifiedNotificationsBadgeOverride(b) : -1;
    if (known >= 0) {
        gBadgeB = known;
        gBadgeBSource = known == 0 ? @"seen here, or X's server says 0" : @"X's server";
    } else {
        gBadgeB = savedB ? savedB.integerValue : 0;
        gBadgeBSource = savedB ? @"dock saved" : @"none";
    }
}

// X's avatar button of the notifications tab while the pair is on it: X's own
// badge (the container's `badgeView`; found as a subview whose class name says
// Badge) is made invisible so A's picture carries one badge, ours; the dimming
// of X's avatar is kept. Only sets what differs (it runs from the button's layout).
static void UNTendAvatarContainer(UIView* container) {
    if (!container) return;
    UIView* ours = nil;
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (UIView* sub in container.subviews) {
        if (sub.tag == kBadgeOursTag) {
            ours = sub;
            continue;
        }
        if (sub.tag == kAvatarHighlightTag) continue;
        NSString* name = NSStringFromClass([sub class]);
        if ([name rangeOfString:@"Badge" options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        [names addObject:name];
        if (sub.alpha != 0.0) {
            sub.alpha = 0.0;
            objc_setAssociatedObject(sub, kUNHidBadgeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    gXBadgeNote = names.count ? [names componentsJoinedByString:@","] : @"none found";
    if (ours && container.subviews.lastObject != ours) [container bringSubviewToFront:ours];
    CGFloat wanted = UNFilterIsB() ? kUnselectedAlpha : 1.0;
    UIView* avatar = UNAvatarIn(container);
    if (avatar && avatar.alpha != wanted) avatar.alpha = wanted;
}

static void UNUpdateBadges(void) {
    UIBarButtonItem* ours = gBBarItem;
    UIView* filter = gFilterView;
    if (!ours && !filter) return;
    if (!UNActive()) return;
    UNReadBadgeCounts();
    if (ours) {
        UIView* side = ours.customView;
        UNSetBadge(gBSideBadge, gBadgeB, CGRectGetWidth(side.bounds), 0);
        UIView* container = UNAvatarContainer();
        if (container) {
            UIView* badge = gASideBadge;
            if (badge.superview != container) {
                [badge removeFromSuperview];
                badge = UNMakeBadge();
                [container addSubview:badge];
                gASideBadge = badge;
            }
            UNSetBadge(badge, gBadgeA, CGRectGetWidth(container.bounds), 0);
            UNTendAvatarContainer(container);
        }
    }
    if ([filter isKindOfClass:[NFBNotifFilterView class]]) [(NFBNotifFilterView*)filter setCountA:gBadgeA countB:gBadgeB];
}

static BOOL gBadgeUpdateQueued;

// Several changes in a row (the defaults notification comes in bursts) are answered once.
static void UNUpdateBadgesSoon(void) {
    if (gBadgeUpdateQueued) return;
    gBadgeUpdateQueued = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gBadgeUpdateQueued = NO;
        @try {
            UNUpdateBadges();
        } @catch (__unused NSException* exception) {
        }
    });
}

// For UnifiedHomeSign.x, which hooks the avatar buttons' layoutSubviews: the
// notifications tab's button was laid out (X may have put its badge back).
void NFBUnifiedNotificationsAvatarLaidOut(UIView* container) {
    if (!gBBarItem || !container || container != UNAvatarContainer()) return;
    UNSizeBPicture();
    UNTendAvatarContainer(container);
}

// 7.3.191 (the user: the top of the notifications tab has no title, it looks
// empty): while the A/B pair sits at the avatar button, the bar's title place
// says "알림" with the @name of the account whose list is shown below it (B's
// in B's colour). What X had there is kept and put back.
static const NSInteger kNotifTitleTag = kFilterTag + 7;
static const void* kUNSavedTitleForNameKey = &kUNSavedTitleForNameKey;
static __weak UIViewController* gTitleParent;
static NSString* gTitleNote = @"not installed";

@interface NFBNotifTitleView : UIView
@property (nonatomic, strong) UILabel* titleLabel;
@property (nonatomic, strong) UILabel* nameLabel;
- (void)refresh;
@end

@implementation NFBNotifTitleView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 180, 36)])) {
        self.tag = kNotifTitleTag;
        self.userInteractionEnabled = NO;
        _titleLabel = [UILabel new];
        _titleLabel.text = @"알림";
        _titleLabel.font = NFBXFont(17, UIFontWeightBold);
        _titleLabel.textColor = [UIColor labelColor];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_titleLabel];
        _nameLabel = [UILabel new];
        _nameLabel.font = NFBXFont(12, UIFontWeightMedium);
        _nameLabel.textAlignment = NSTextAlignmentCenter;
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [self addSubview:_nameLabel];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitHeader;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    BOOL two = self.nameLabel.text.length > 0;
    self.titleLabel.frame = CGRectMake(0, two ? 0 : 7, width, 21);
    self.nameLabel.frame = CGRectMake(0, 20, width, 15);
    self.nameLabel.hidden = !two;
}
- (CGSize)intrinsicContentSize {
    return CGSizeMake(180, 36);
}
- (void)refresh {
    BOOL showingB = UNFilterIsB();
    id account = showingB ? UNBAccount() : UNCurrentAccount();
    NSString* handle = UNHandle(account);
    if (handle.length && ![handle hasPrefix:@"@"]) handle = [@"@" stringByAppendingString:handle];
    NSString* next = handle ?: @"";
    NSString* before = self.nameLabel.text ?: @"";
    if (self.window && before.length && next.length && ![before isEqualToString:next]) {
        CATransition* swap = [CATransition animation];
        swap.duration = 0.25;
        swap.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        if (UIAccessibilityIsReduceMotionEnabled()) {
            swap.type = kCATransitionFade;
        } else {
            swap.type = kCATransitionPush;
            swap.subtype = showingB ? kCATransitionFromTop : kCATransitionFromBottom;
        }
        [self.nameLabel.layer addAnimation:swap forKey:@"nfbSwap"];
        self.clipsToBounds = YES;
    }
    self.nameLabel.text = next;
    self.nameLabel.textColor = showingB ? NFBUnifiedBColor() : [UIColor secondaryLabelColor];
    self.accessibilityLabel = [NSString stringWithFormat:@"알림 %@", handle ?: @""];
    [self setNeedsLayout];
}
@end

static void UNRemoveNotifTitle(void) {
    UIViewController* parent = gTitleParent;
    gTitleParent = nil;
    if (!parent) return;
    UINavigationItem* item = parent.navigationItem;
    id saved = objc_getAssociatedObject(parent, kUNSavedTitleForNameKey);
    if (item.titleView && item.titleView.tag == kNotifTitleTag) {
        item.titleView = [saved isKindOfClass:[UIView class]] ? (UIView*)saved : nil;
    }
    objc_setAssociatedObject(parent, kUNSavedTitleForNameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gTitleNote = @"removed";
}

static void UNRefreshNotifTitle(void) {
    UIViewController* parent = gTitleParent;
    UIView* view = parent.navigationItem.titleView;
    if ([view isKindOfClass:[NFBNotifTitleView class]]) [(NFBNotifTitleView*)view refresh];
}

static void UNInstallNotifTitle(UIViewController* parent) {
    if (!parent) return;
    UINavigationItem* item = parent.navigationItem;
    if (item.titleView && item.titleView.tag == kNotifTitleTag) {
        gTitleParent = parent;
        UNRefreshNotifTitle();
        return;
    }
    if (item.titleView && item.titleView.tag == kFilterTag) return;  // the switch is there
    if (gTitleParent && gTitleParent != parent) UNRemoveNotifTitle();
    objc_setAssociatedObject(parent, kUNSavedTitleForNameKey, item.titleView ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NFBNotifTitleView* title = [[NFBNotifTitleView alloc] initWithFrame:CGRectZero];
    item.titleView = title;
    gTitleParent = parent;
    [title refresh];
    gTitleNote = @"title view set";
    __weak NFBNotifTitleView* weakTitle = title;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NFBNotifTitleView* shown = weakTitle;
        gTitleNote = shown.window ? @"title view shown" : @"title view set, not in a window after 1s";
    });
}

// Where the switch goes: at the notifications tab's avatar button; if that
// button cannot be told (or our item is not in a window after 1s), the title
// place; if the bar shows no title view either, the top of the list.
static void UNInstallSwitch(UIViewController* parent) {
    if (!parent || !parent.isViewLoaded) return;
    BOOL placed = NO;
    @try {
        placed = !gAvatarBarFailed && UNInstallAvatarSwitch(parent);
    } @catch (NSException* exception) {
        UNLog([NSString stringWithFormat:@"avatar switch threw %@", exception.name]);
        UNRemoveAvatarSwitch();
        gAvatarBarFailed = YES;
    }
    if (!placed) {
        if (!gAvatarBarFailed && [gFilterPlace isEqualToString:@"not installed"]) {
            UNLog(@"avatar button of the notifications tab not found; title place instead");
        }
        UNInstallFilter(parent);
        return;
    }
    if (gFilterView || gFilterParent) UNRemoveFilter(parent);
    UNInstallNotifTitle(parent);  // 7.3.191
    if (![gFilterPlace hasPrefix:@"avatar bar"]) UNLog(@"switch placed at the avatar button (second bar item)");
    gFilterPlace = @"avatar bar (second bar item)";
    UNUpdateBadgesSoon();
    __weak UIViewController* weakParent = parent;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController* strongParent = weakParent;
        UIBarButtonItem* ours = gBBarItem;
        if (!strongParent || !strongParent.view.window || !gAVisible || !ours || ours.customView.window || !UNActive()) return;
        // The bar did not show our item: the title place instead.
        gAvatarBarFailed = YES;
        UNLog(@"B's picture not shown next to the avatar button; title place instead");
        UNRemoveAvatarSwitch();
        UNInstallFilter(strongParent);
    });
}

// Everything of the switch off every bar, X's own back as it was.
static void UNRemoveSwitch(UIViewController* parent) {
    UNRemoveNotifTitle();
    UNRemoveAvatarSwitch();
    UNRemoveFilter(parent);
}

// For UnifiedTimeline.x. A view inside B's screen on screen (while it is B's):
// what is tapped there is B's.
BOOL NFBUnifiedNotificationsIsBView(UIView* view) {
    // 7.3.199: in halves only B's half is B's; A's half is A's.
    UIView* area = gLiveSplit ? gBPane : gBLiveHost;
    return area && view && [view isDescendantOfView:area] && UNLiveValid();
}

// For UnifiedTimeline.x. A tweet of B's notifications, while B's screen is the
// one being looked at: opened or reacted to from there it is B's.
BOOL NFBUnifiedNotificationIsBStatus(long long statusID) {
    return statusID > 0 && [gBNotifStatusIDs containsObject:@(statusID)] && UNLiveValid() && UNLiveOnTop() && UNSplitSaysB();
}

// UnifiedTimeline.x calls this once it treats NFBUnifiedNotificationsIsBView()
// as a B screen (reactions there go out as B); until then they are stopped here.
void NFBUnifiedNotificationsReactionsWired(void) {
    gReactionsWired = YES;
}

// For the dock (AccountBubbles.x), when `account` is B: 0 when B's
// notifications were looked at here and no different number came since, else
// the number X's server gave for B (7.3.233);
// -1 = no opinion, use the dock's own number.
NSInteger NFBUnifiedNotificationsBadgeOverride(id account) {
    // 7.3.153: only while the mode is on; a single account's dock number is its own.
    if (!UNActive()) return -1;
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary* seen = [defaults dictionaryForKey:kNotifSeenKey];
    NSString* accountID = UNAccountID(account);
    // 7.3.233: X's server's number for B comes before the dock's saved one.
    NSNumber* server = [accountID isEqualToString:[defaults stringForKey:@"kemo_unified_b_id"]] ? UNBServerCount(accountID) : nil;
    if (!seen || !accountID || ![seen[@"id"] isEqual:accountID]) return server ? server.integerValue : -1;
    NSNumber* stored = server ?: UNDockStored(accountID) ?: @(-1);
    if (![stored isEqual:seen[@"base"]]) {
        // A new number came since: that one counts again.
        [defaults removeObjectForKey:kNotifSeenKey];
        UNLog([NSString stringWithFormat:@"B's number is now %@; local hide ended", stored]);
        return server ? server.integerValue : -1;
    }
    return 0;
}

NSInteger NFBUnifiedNotificationsBadgeCountForB(void) {
    return NFBUnifiedNotificationsBadgeOverride(UNAccountForID([[NSUserDefaults standardUserDefaults] stringForKey:@"kemo_unified_b_id"]));
}

// What X's push router holds for an account (diagnostics only: the shape of
// -[T1PushNotificationRouter badgeCountsForUserID] is not in the dump).
static NSString* UNRouterBadgeNote(NSString* accountID) {
    @try {
        Class routerClass = objc_getClass("T1PushNotificationRouter");
        SEL shared = NSSelectorFromString(@"defaultRouter");
        if (!routerClass || ![routerClass respondsToSelector:shared]) return @"no router";
        id router = ((id (*)(id, SEL))objc_msgSend)(routerClass, shared);
        id counts = UNGetter(router, @"badgeCountsForUserID");
        if (![counts isKindOfClass:[NSDictionary class]]) return @"no dictionary";
        NSDictionary* dictionary = counts;
        id value = accountID ? (dictionary[accountID] ?: dictionary[@(accountID.longLongValue)]) : nil;
        if (!value) {
            return [NSString stringWithFormat:@"no entry (%lu keys of %@)", (unsigned long)dictionary.count,
                                              NSStringFromClass([dictionary.allKeys.firstObject class]) ?: @"-"];
        }
        NSString* text = [value description];
        if (text.length > 80) text = [[text substringToIndex:80] stringByAppendingString:@"…"];
        return [NSString stringWithFormat:@"%@ %@", NSStringFromClass([value class]), text];
    } @catch (__unused NSException* exception) {
        return @"(threw)";
    }
}

// A reaction button inside B's screen: X's own path may pick the account in
// use, so it is stopped unless UnifiedTimeline.x sends it as B.
static BOOL UNStopInlineAction(id actionsView) {
    UIView* host = gLiveSplit ? gBPane : gBLiveHost;  // 7.3.199: A's half is A's own
    if (!host || ![actionsView isKindOfClass:[UIView class]] || ![(UIView*)actionsView isDescendantOfView:host]) return NO;
    BOOL valid = UNLiveValid();
    if (valid && gReactionsWired) return NO;
    gReactionsBlocked++;
    NFBShowNotice(valid ? @"B 계정 알림이에요. 여기서는 반응을 막아뒀어요. 게시물을 열어서 반응해 주세요"
                        : @"계정 설정이 바뀌어서 막았어요");
    return YES;
}

// A tweet opened from B's screen: X's own code there holds B's account; if it
// passed A's anyway, B's goes in instead.
static id UNAccountForTweetScreen(id account, long long statusID, id viewModel) {
    @try {
        if (!gBLive || !UNLiveValid() || !UNLiveOnTop()) return account;
        if (!UNSplitSaysB()) return account;  // 7.3.199: opened from A's half
        NSString* accountID = UNAccountID(account);
        if (!accountID || ![accountID isEqualToString:UNAccountID(UNCurrentAccount())]) return account;
        BOOL known = NO;
        for (NSNumber* candidate in @[ @(statusID), @(UNNumber(viewModel, @"statusID")),
                                       @(UNNumber(UNGetter(viewModel, @"representedStatus"), @"statusID")) ]) {
            if (candidate.longLongValue > 0 && [gBNotifStatusIDs containsObject:candidate]) known = YES;
        }
        id b = UNBAccount();
        if (!known || !b) return account;
        gOpenedAsB++;
        UNLog([NSString stringWithFormat:@"tweet %lld from B's notifications: X passed A, opened as B", statusID]);
        return b;
    } @catch (__unused NSException* exception) {
        return account;
    }
}

// Unified mode is off (a single account in use, or the feature off): nothing
// of this file stays. B's screens go, the switch goes, what was learnt goes;
// X's own notifications list is all that is left. The saved switch position
// stays for the next time unified is on.
static void UNDeactivate(NSString* why) {
    BOOL had = gBLive || gBNotifController || gFilterView || gBBarItem || gANotifController;
    UNTearDown(why);
    UNRemoveLive(why);
    UNRemoveSwitch(gANotifController);
    gANotifController = nil;
    gAVisible = NO;
    gANotifSections = nil;
    gBNotifSections = nil;
    gBLiveSections = nil;
    [gBNotifStatusIDs removeAllObjects];
    gBSeenSignature = nil;
    if (had) UNLog([NSString stringWithFormat:@"unified not active: cleared (%@)", why]);
}

static BOOL gDeactivateQueued;

// Not from inside X's list update: on the next turn of the main queue.
static void UNDeactivateSoon(void) {
    if (gDeactivateQueued) return;
    gDeactivateQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gDeactivateQueued = NO;
        @try {
            if (!UNActive()) UNDeactivate(@"found inactive");
        } @catch (__unused NSException* exception) {
        }
    });
}

// Sections handed to a list on B's off-screen screen, or on A's own.
static void UNSawSections(id controller, NSArray* sections) {
    // 7.3.151: nothing of this file is in play (unified off, or the
    // notifications tab not opened yet): straight back.
    if (!gBLive && !gBNotifController && !gANotifController) return;
    if (![controller isKindOfClass:[UIViewController class]] || !sections) return;
    if (!UNActive()) {
        UNDeactivateSoon();
        return;
    }
    UIViewController* list = controller;
    if (gBLive && UNIsInside(list, gBLive)) {
        // B's screen on screen: what it lists, which tweets are B's, and
        // whether a new batch is being looked at.
        gBLiveUpdates++;
        gBLiveSections = sections;
        gBLiveListClass = NSStringFromClass([list class]);
        UNNoteBStatuses(sections);
        NSString* top = UNTopSignature(sections);
        if (top) gBLiveTop = top;
        UNEvaluateSeen();
        return;
    }
    if (gBNotifController && UNIsInside(list, gBNotifController)) {
        gBNotifArrivals++;
        gBNotifSections = sections;
        gBNotifListClass = NSStringFromClass([list class]);
        UNLog([NSString stringWithFormat:@"B sections %lu", (unsigned long)gBNotifArrivals]);
        if (gBNotifArrivals >= 2) {
            dispatch_async(dispatch_get_main_queue(), ^{
                UNTearDown(@"two updates");
            });
        }
        return;
    }
    UIViewController* a = gANotifController;
    if (a && UNIsInside(list, a)) {
        gANotifSections = sections;
        gANotifListClass = NSStringFromClass([list class]);
    }
}

// A list's last sections, summarised now (the dump was asked for).
static NSString* UNSectionsText(NSArray* sections, NSString* listClass, NSUInteger updates, NSString* none) {
    if (!sections) return none;
    @try {
        return [NSString stringWithFormat:@"%@ (update %lu) %@%@", listClass ?: @"?", (unsigned long)updates, UNSummarise(sections),
                                          UNDatedNote(sections)];
    } @catch (NSException* exception) {
        return [NSString stringWithFormat:@"(summary threw %@)", exception.name];
    }
}

static UIScrollView* UNVerticalList(UIView* view, UIView* skip, int depth);

// 7.3.182: where B's screen sits and where its list starts, beside A's.
static NSString* UNLiveGeometry(void) {
    UIViewController* parent = gBLiveParent;
    if (!gBLiveHost || !parent) return @"(B not shown)";
    UIScrollView* bList = UNVerticalList(gBLiveHost, nil, 0);
    UIScrollView* aList = UNVerticalList(parent.view, gBLiveHost, 0);
    NSString* (^describe)(UIScrollView*) = ^NSString*(UIScrollView* list) {
        if (!list) return @"not found";
        CGRect inParent = [list convertRect:list.bounds toView:parent.view];
        return [NSString stringWithFormat:@"%@ at y %.0f h %.0f, inset top %.0f bottom %.0f, offset %.0f",
                                          NSStringFromClass([list class]), CGRectGetMinY(inParent), CGRectGetHeight(inParent),
                                          list.adjustedContentInset.top, list.adjustedContentInset.bottom, list.contentOffset.y];
    };
    return [NSString stringWithFormat:@"host %@ in screen %@ (safe top %.0f bottom %.0f) | B list: %@ | A list: %@",
                                      NSStringFromCGRect(gBLiveHost.frame), NSStringFromCGRect(parent.view.bounds),
                                      parent.view.safeAreaInsets.top, parent.view.safeAreaInsets.bottom, describe(bList),
                                      describe(aList)];
}

NSString* NFBUnifiedNotificationsDebugText(void) {
    NSMutableString* out = [NSMutableString string];
    BOOL active = UNActive();
    [out appendFormat:@"active=%d B=%@ reading=%d last=%@\n", active, UNBAccount() ? @"found" : @"missing",
                      gBNotifController != nil,
                      gBNotifLast > 0 ? [NSString stringWithFormat:@"%.0fs ago", CFAbsoluteTimeGetCurrent() - gBNotifLast] : @"never"];
    // 7.3.151, step 2.
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    NSString* aID = UNAccountID(UNCurrentAccount());
    NSString* bID = [defaults stringForKey:@"kemo_unified_b_id"];
    [out appendFormat:@"merge: not interleaved (separated variant): A rows untouched, B rows inserted 0, unknown-shape skipped 0\n"];
    [out appendFormat:@"filter=%@ (saved %@) control=%@ | B on screen=%d valid=%d onTop=%d updates=%lu top=%@\n",
                      UNFilterIsB() ? @"B" : @"A", [defaults objectForKey:kNotifFilterKey] ?: @"(unset)", gFilterPlace,
                      gBLive != nil, UNLiveValid(), UNLiveOnTop(), (unsigned long)gBLiveUpdates, gBLiveTop ?: @"-"];
    NSDictionary* seen = [defaults dictionaryForKey:kNotifSeenKey];
    [out appendFormat:@"B seen: batches=%lu last top=%@ local hide=%@ | silent read: viewed calls stopped=%lu\n",
                      (unsigned long)gBSeenBatches, gBSeenSignature ?: @"-",
                      seen ? [NSString stringWithFormat:@"on for %@ (dock number then %@)", seen[@"id"], seen[@"base"]] : @"off",
                      (unsigned long)gSilentViewedStopped];
    [out appendFormat:@"tab again: %@ (toggles %lu) on %@, list: %@ | xnav scroll-to-top calls %lu (skipped after long press %lu)%c", gTabRetapNote,
                      (unsigned long)gTabRetapToggles, gTabRetapClass, gTabRetapSeen, (unsigned long)gTabXNavCalls,
                      (unsigned long)gTabLongPressSkips, 10];
    UIView* glassContainer = UNAvatarContainer();
    [out appendFormat:@"avatar pair: A rect %@ in button %@, B item %@%c", NSStringFromCGRect(UNAvatarRectIn(glassContainer)),
                      NSStringFromCGRect(glassContainer.bounds), NSStringFromCGRect(gBBarItem.customView.bounds), 10];
    [out appendFormat:@"B picture size=%.0f (X's avatar) | badge style: %@ (colour source when not measured: %@) | ", gBPictureSize, gBadgeStylePath, gBadgeColorSource];
    [out appendFormat:@"picture badges: A=%ld (%@) B=%ld (%@) | X's own badge on the avatar: %@ (made invisible while ours shows)\n",
                      (long)gBadgeA, gBadgeASource, (long)gBadgeB, gBadgeBSource, gXBadgeNote];
    [out appendFormat:@"B number from X's server: %@ | asked %lu, taken %lu, X's updates read=%d | %@\n", UNBServerCount(bID) ?: @"(none)",
                      (unsigned long)gBCountAsks, (unsigned long)gBCountAnswers, gBCountHooked, gBCountNote];
    if (active) {
        [out appendFormat:@"badge A: dock saved %@, push router %@\n", UNDockStored(aID) ?: @"(none)", UNRouterBadgeNote(aID)];
        [out appendFormat:@"badge B: dock saved %@, push router %@, override %ld\n", UNDockStored(bID) ?: @"(none)",
                          UNRouterBadgeNote(bID), (long)NFBUnifiedNotificationsBadgeCountForB()];
    }
    [out appendFormat:@"B tweets known=%lu opened as B here=%lu | reactions in B screen: wired=%d stopped=%lu\n",
                      (unsigned long)gBNotifStatusIDs.count, (unsigned long)gOpenedAsB, gReactionsWired,
                      (unsigned long)gReactionsBlocked];
    [out appendFormat:@"B layout: %@\n", UNLiveGeometry()];
    [out appendFormat:@"B tabs (모두/멘션): %@\n", gStripNote];
    [out appendFormat:@"split (반반 보기): setting %d, %@, last touch %@\n", UNSplitOn(), gLiveSplit ? gSplitNote : @"not shown",
                      gSplitTouchSide == 2 ? @"B's half" : gSplitTouchSide == 1 ? @"A's half" : @"-"];
    [out appendFormat:@"title: %@\n", gTitleNote];
    [out appendFormat:@"-- B (on screen) --\n%@\n", UNSectionsText(gBLiveSections, gBLiveListClass, gBLiveUpdates, @"(not shown)")];
    [out appendFormat:@"-- B (off screen) --\n%@\n-- A (on screen) --\n%@\n",
                      UNSectionsText(gBNotifSections, gBNotifListClass, gBNotifArrivals, @"(not read yet)"),
                      UNSectionsText(gANotifSections, gANotifListClass, 0, @"(not read yet)")];
    @synchronized(UNLock()) {
        [out appendFormat:@"%@\n", gNotifLog.count ? [gNotifLog componentsJoinedByString:@"\n"] : @"(no events)"];
    }
    return out;
}

// A's list in A's notifications screen `a`, being pulled by the user right now.
static BOOL UNIsUserPull(UIViewController* list) {
    UIViewController* a = gANotifController;
    if (!a || !gAVisible || !UNIsInside(list, a) || (gBLive && UNIsInside(list, gBLive))) return NO;
    UIScrollView* scroll = list.isViewLoaded ? UNListScrollView(list.view, 0) : nil;
    return scroll && (scroll.isTracking || scroll.isDragging || scroll.isDecelerating);
}

// A list of B's off-screen (silent) screen.
static BOOL UNIsSilentList(id controller) {
    UIViewController* silent = gBNotifController;
    return silent && [controller isKindOfClass:[UIViewController class]] && UNIsInside((UIViewController*)controller, silent);
}

%hook T1NotificationsViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    @try {
        UIViewController* controller = (UIViewController*)self;
        // 7.3.199: A's half is a screen of ours too, not A's tab.
        if (controller == gBNotifController || controller == gBLive || controller == gALive) return;
        if (!UNActive()) {
            // 7.3.151: a single account in use: X's own screen, nothing of ours.
            UNDeactivate(@"notifications tab appeared with unified off");
            UNRemoveSwitch(controller);
            return;
        }
        if (UNGetter(controller, @"account") != UNCurrentAccount()) return;
        gANotifController = controller;
        gAVisible = YES;
        UNEnsurePair();
        UNInstallSwitch(controller);
        UNSyncLive(controller);
        UNEvaluateSeen();
        if (!gBLive) NFBUnifiedAskBBadge(30, @"notifications tab");
        // After A's tab has settled.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try {
                UNReadB(NO);
            } @catch (NSException* exception) {
                UNLog([NSString stringWithFormat:@"read B threw %@", exception.name]);
            }
        });
    } @catch (__unused NSException* exception) {
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if ((UIViewController*)self == gANotifController) gAVisible = NO;
}

- (void)viewDidLayoutSubviews {
    %orig;
    @try {
        if (gBLiveHost && (UIViewController*)self == gBLiveParent) UNLayoutLive();
    } @catch (__unused NSException* exception) {
    }
}

%end

%hook T1URTViewController

// The user's own pull-to-refresh on A's notifications list reads B again too
// (off screen, at most every 30s).
- (void)loadTop:(id)sender {
    %orig;
    @try {
        if (gANotifController && !gBLive && !gBNotifController && UNIsUserPull((UIViewController*)self) && UNActive()) {
            NFBUnifiedAskBBadge(30, @"notifications pulled");
            UNReadB(YES);
        }
    } @catch (__unused NSException* exception) {
    }
}

// B's screen read off screen is nobody looking at B's notifications: its
// "these rows were viewed" call (what X's seen-marking starts from) is dropped
// for that instance only. B's screen on screen and A's own keep X's.
- (void)markAsViewedHelper:(id)helper didViewCells:(id)cells {
    if (UNIsSilentList(self)) {
        gSilentViewedStopped++;
        return;
    }
    %orig;
}

%end

%hook TFNMarkAsViewedHelper

- (void)_markAsViewed {
    if (gBNotifController && UNIsSilentList(UNGetter(self, @"dataViewController"))) {
        gSilentViewedStopped++;
        return;
    }
    %orig;
}

%end

%hook TTAStatusInlineActionsView

- (void)didTapInlineActionButton:(id)button {
    if (UNStopInlineAction(self)) return;
    %orig;
}

- (void)didTapInlineActionButton:(id)button withPrompt:(id)prompt menuItem:(long long)menuItem {
    if (UNStopInlineAction(self)) return;
    %orig;
}

- (void)inlineActionButtonDidRecognizeLongPressBegan:(id)button {
    if (UNStopInlineAction(self)) return;
    %orig;
}

- (void)didTriggerAlternateActionInInlineActionButton:(id)button {
    if (UNStopInlineAction(self)) return;
    %orig;
}

%end

%hook T1ConversationContainerViewController

- (id)initWithAccount:(id)account
                    statusID:(long long)statusID
     statusNavigationContext:(id)navigationContext
               scribeContext:(id)scribeContext
    sourceNavigationMetadata:(id)sourceMetadata
  overrideNavigationMetadata:(id)overrideMetadata
 shouldIncludeReferrerParams:(BOOL)referrer
shouldStartQuickPromoteOnOpen:(BOOL)quickPromote
           excludedStatusIDs:(id)excluded {
    return %orig(UNAccountForTweetScreen(account, statusID, nil), statusID, navigationContext, scribeContext, sourceMetadata,
                 overrideMetadata, referrer, quickPromote, excluded);
}

- (id)initWithAccount:(id)account
                    viewModel:(id)viewModel
      statusNavigationContext:(id)navigationContext
                scribeContext:(id)scribeContext
     sourceNavigationMetadata:(id)sourceMetadata
   overrideNavigationMetadata:(id)overrideMetadata
  shouldIncludeReferrerParams:(BOOL)referrer
shouldNotifyDisplayLatestEdit:(BOOL)notifyEdit
shouldStartQuickPromoteOnOpen:(BOOL)quickPromote
            excludedStatusIDs:(id)excluded {
    return %orig(UNAccountForTweetScreen(account, UNNumber(viewModel, @"statusID"), viewModel), viewModel, navigationContext,
                 scribeContext, sourceMetadata, overrideMetadata, referrer, notifyEdit, quickPromote, excluded);
}

%end

%hook TFNItemsDataViewController

- (void)setSections:(NSArray*)sections restoreScrollPosition:(BOOL)restoreScrollPosition {
    %orig;
    @try {
        UNSawSections(self, sections);
    } @catch (__unused NSException* exception) {
    }
}

- (void)updateSections:(NSArray*)sections
    reconfigureItemIdentifiers:(NSArray*)identifiers
              withRowAnimation:(long long)animation
                    completion:(id)completion {
    %orig;
    @try {
        UNSawSections(self, sections);
    } @catch (__unused NSException* exception) {
    }
}

%end

// 7.3.152: the notifications tab tapped again while it is already showing.
// X 12.44 (T1Twitter dump): -[T1TabNavigationController
// handleTabSelectionIfAlreadySelected] v16@0:8. On the notifications tab's own
// navigation controller, at its root, with the A | B switch up: when the list
// on screen is at its top, the tap does what a tap on the avatar pair does (the
// list goes over to the other account); when it is scrolled down, the tap
// scrolls it to the top as X does (A's list by X's own code, B's embedded
// list here, since X's code only knows A's). Anywhere else, and with unified
// off, X's own.
// 7.3.161: the user asked for the switch on a long press of the tab instead;
// a tap now only scrolls to the top (see UNTabRetapToggles).

// The list being looked at inside `view`. 7.3.159: the first big table or
// collection view found was the screen's sideways pager (모두 / 우선 알림 / 멘션,
// a collection view that never scrolls down), so every tap read "at the top"
// and switched. The pager is passed through, and of its pages the one on
// screen is taken. `skip`: a subtree not to look in (B's embedded screen).
static UIScrollView* UNVerticalList(UIView* view, UIView* skip, int depth) {
    if (!view || depth > 14 || view == skip || view.hidden) return nil;
    if (([view isKindOfClass:[UITableView class]] || [view isKindOfClass:[UICollectionView class]]) && view.window &&
        CGRectGetHeight(view.bounds) > 200) {
        UIScrollView* scroll = (UIScrollView*)view;
        BOOL sideways = scroll.contentSize.width > CGRectGetWidth(scroll.bounds) + 1 || scroll.pagingEnabled;
        if (!sideways) {
            CGRect inWindow = [scroll convertRect:scroll.bounds toView:nil];
            CGRect seen = CGRectIntersection(inWindow, scroll.window.bounds);
            if (!CGRectIsNull(seen) && CGRectGetWidth(seen) >= CGRectGetWidth(inWindow) / 2) return scroll;
            return nil;  // a page off to the side
        }
    }
    for (UIView* sub in view.subviews) {
        UIScrollView* found = UNVerticalList(sub, skip, depth + 1);
        if (found) return found;
    }
    return nil;
}

static CFAbsoluteTime gTabRetapAt;
static CFAbsoluteTime gTabLongPressAt;  // 7.3.161: when a long press last switched

// 7.3.161: the switch is a long press on the notifications tab, no longer a
// tap. `longPress` NO (a tap on the tab already showing): B's list scrolled
// down goes to the top here, everything else is X's own (A's list to the
// top); nothing switches. `longPress` YES: the list goes over to the other
// account, wherever it is scrolled.
static BOOL UNTabRetapToggles(UINavigationController* navigation, BOOL longPress) {
    if (![NSThread isMainThread] || ![navigation isKindOfClass:[UINavigationController class]]) return NO;
    // One tap is answered once, whichever way it was noticed.
    if (CFAbsoluteTimeGetCurrent() - gTabRetapAt < 0.6) return NO;
    UIViewController* a = gANotifController;
    UIViewController* root = navigation.viewControllers.firstObject;
    if (!a || !root || !UNIsInside(a, root)) return NO;  // another tab
    if (!gAVisible || navigation.viewControllers.count != 1 || navigation.presentedViewController) {
        gTabRetapNote = @"notifications tab, not at its root: X's own";
        return NO;
    }
    if (!UNActive() || (!gBBarItem && !gFilterView)) {
        gTabRetapNote = @"notifications tab, no switch up: X's own";
        return NO;
    }
    if (longPress) {
        gTabRetapAt = CFAbsoluteTimeGetCurrent();
        gTabLongPressAt = gTabRetapAt;
        gTabRetapToggles++;
        gTabRetapNote = @"long press: toggled";
        UNSwitchTo(!UNFilterIsB(), @"notifications tab long press");
        return YES;
    }
    BOOL onB = UNFilterIsB() && gBLiveHost && UNLiveValid();
    UIScrollView* list = onB ? UNVerticalList(gBLiveHost, nil, 0) : UNVerticalList(a.view, gBLiveHost, 0);
    if (list) {
        CGFloat top = -list.adjustedContentInset.top;
        // 7.3.155: X's own word for "at the top" when the list has it
        // (-tfn_isScrolledToTop, B16@0:8, a category in XServiceLibraries);
        // 7.3.152 compared offsets itself and on the device never saw the top.
        BOOL scrolled = list.contentOffset.y > top + 8;
        SEL atTop = NSSelectorFromString(@"tfn_isScrolledToTop");
        if ([list respondsToSelector:atTop]) {
            NSMethodSignature* signature = [list methodSignatureForSelector:atTop];
            if (signature.numberOfArguments == 2 && signature.methodReturnType[0] == 'B') {
                scrolled = !((BOOL (*)(id, SEL))objc_msgSend)(list, atTop);
            }
        }
        // Scrolled by offset counts too, whatever X's own word is.
        if (list.contentOffset.y > top + 8) scrolled = YES;
        gTabRetapSeen = [NSString stringWithFormat:@"%@ offset %.1f, inset top %.1f, scrolled=%d", NSStringFromClass([list class]),
                                                   list.contentOffset.y, -top, scrolled];
        if (scrolled) {
            if (!onB) {
                gTabRetapNote = @"A's list scrolled down: X's own (to the top)";
                return NO;
            }
            gTabRetapAt = CFAbsoluteTimeGetCurrent();
            [list setContentOffset:CGPointMake(list.contentOffset.x, top) animated:YES];
            gTabRetapNote = @"B's list scrolled down: to the top";
            return YES;
        }
    }
    // 7.3.161: a tap no longer switches (a long press does).
    gTabRetapNote = list ? @"tap at the top: X's own (long press switches)" : @"tap, list not found: X's own";
    return NO;
}

// One tap is answered once: a subclass's method calling the base class's
// comes through here twice.
static BOOL UNTabRetapAnswer(id navigation) {
    gTabRetapClass = NSStringFromClass([navigation class]);
    BOOL toggled = NO;
    @try {
        toggled = UNTabRetapToggles((UINavigationController*)navigation, NO);
    } @catch (__unused NSException* exception) {
        toggled = NO;
    }
    return toggled;
}

%group UnifiedNotifTabRetap

%hook T1TabNavigationController

- (void)handleTabSelectionIfAlreadySelected {
    if (gTabRetapInside) {
        %orig;
        return;
    }
    if (UNTabRetapAnswer(self)) return;
    gTabRetapInside = YES;
    %orig;
    gTabRetapInside = NO;
}

%end

%end

// 7.3.155: the subclasses that have a method of their own for it (12.44
// T1Twitter dump: T1TimelineNavigationController and T1GuideNavigationController
// each implement -handleTabSelectionIfAlreadySelected); the base class's hook
// is not reached when they do not call it.
%group UnifiedNotifTabRetapTimeline

%hook T1TimelineNavigationController

- (void)handleTabSelectionIfAlreadySelected {
    if (gTabRetapInside) {
        %orig;
        return;
    }
    if (UNTabRetapAnswer(self)) return;
    gTabRetapInside = YES;
    %orig;
    gTabRetapInside = NO;
}

%end

%end

%group UnifiedNotifTabRetapGuide

%hook T1GuideNavigationController

- (void)handleTabSelectionIfAlreadySelected {
    if (gTabRetapInside) {
        %orig;
        return;
    }
    if (UNTabRetapAnswer(self)) return;
    gTabRetapInside = YES;
    %orig;
    gTabRetapInside = NO;
}

%end

%end

// 7.3.156 (device dump of 7.3.155: "tab again: never called"). The tabs'
// navigation controllers are XNAVNavigationController here, not
// T1TabNavigationController, so none of the hooks above is reached. What a
// tap on the tab already showing does there is scroll to the top:
// -xnav_scrollToTopAnimated:completion: (B28@0:8B16@?20), a category method
// on the navigation controller (XServiceLibraries dump, category TFNUISwift,
// next to pushViewController:animated:completion:). X's own call always runs;
// when the finger came down on the tab bar and the list was already at its
// top, the list then goes over to the other account.

%group UnifiedNotifTabRetapXNav

%hook UINavigationController

- (BOOL)xnav_scrollToTopAnimated:(BOOL)animated completion:(id)completion {
    // 7.3.158: only counted (the tap itself is read from the touch, below).
    gTabXNavCalls++;
    // 7.3.161: the finger of a long press that switched lifts as a tap on the
    // tab; X's scroll-to-top for it is not wanted.
    if (gTabLongPressAt > 0 && CFAbsoluteTimeGetCurrent() - gTabLongPressAt < 1.5) {
        gTabLongPressSkips++;
        return NO;
    }
    return %orig;
}

%end

%end

// 7.3.158 (device dumps of 7.3.155 and 7.3.157: "tab again: never called",
// with every hook above installed). None of X's own methods tried is called
// for a tap on the tab already showing, so the tap is read from the touch
// itself. A finger that comes down inside the tab bar's selection pill
// (XNavigation.TabBarView > XNavigation.TabBarPill, both in the device's view
// tree; the pill sits on the selected tab), while A's notifications screen is
// the one showing, and lifts within half a second without moving, is a tap on
// the notifications tab again. It is answered before X gets the touch's end:
// at the top the list goes over to the other account, scrolled down nothing
// is done here and X scrolls it up. Looked at only while the switch is up.
static __weak UITouch* gTabTouch;
static CGPoint gTabTouchStart;
static NSTimeInterval gTabTouchAt;
static BOOL gTabTouchLongFired;
static NSUInteger gTabTouchSerial;
static const NSTimeInterval kTabLongPress = 0.45;

// 7.3.161: a finger still down on the pill, not moved, after kTabLongPress
// switches the list to the other account (with a tap of haptics). The lift
// that follows does nothing here.
static void UNTabLongPressCheck(NSUInteger serial) {
    UITouch* touch = gTabTouch;
    if (!touch || serial != gTabTouchSerial || gTabTouchLongFired) return;
    if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled) return;
    CGPoint now = [touch locationInView:nil];
    if (hypot(now.x - gTabTouchStart.x, now.y - gTabTouchStart.y) > 12) return;
    UIViewController* a = gANotifController;
    UINavigationController* navigation = a.navigationController;
    if (!gAVisible || !navigation) return;
    gTabRetapClass = @"long press on the selection pill";
    BOOL toggled = NO;
    @try {
        toggled = UNTabRetapToggles(navigation, YES);
    } @catch (__unused NSException* exception) {
        toggled = NO;
    }
    if (!toggled) return;
    gTabTouchLongFired = YES;
    NFBHapticCommit();
}

static UIView* UNPillIn(UIView* view, int depth) {
    if (!view || depth > 4) return nil;
    for (UIView* sub in view.subviews) {
        if ([NSStringFromClass([sub class]) hasSuffix:@"TabBarPill"]) return sub;
        UIView* found = UNPillIn(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void UNTabTouches(UIEvent* event) {
    for (UITouch* touch in event.allTouches) {
        if (touch.phase == UITouchPhaseBegan) {
            gTabTouch = nil;
            if (event.allTouches.count != 1) continue;
            UIView* bar = touch.view;
            while (bar && ![NSStringFromClass([bar class]) hasSuffix:@"XNavigation.TabBarView"] &&
                   ![NSStringFromClass([bar class]) hasSuffix:@"10TabBarView"]) {
                bar = bar.superview;
            }
            UIView* pill = UNPillIn(bar, 0);
            if (!pill || pill.hidden) continue;
            if (!CGRectContainsPoint(pill.bounds, [touch locationInView:pill])) continue;
            gTabTouch = touch;
            gTabTouchStart = [touch locationInView:nil];
            gTabTouchAt = touch.timestamp;
            gTabTouchLongFired = NO;
            NSUInteger serial = ++gTabTouchSerial;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kTabLongPress * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                @try {
                    UNTabLongPressCheck(serial);
                } @catch (__unused NSException* exception) {
                }
            });
        } else if (touch == gTabTouch && touch.phase == UITouchPhaseMoved) {
            CGPoint now = [touch locationInView:nil];
            if (!gTabTouchLongFired && hypot(now.x - gTabTouchStart.x, now.y - gTabTouchStart.y) > 12) gTabTouch = nil;
        } else if (touch == gTabTouch && touch.phase == UITouchPhaseEnded) {
            gTabTouch = nil;
            if (gTabTouchLongFired) {
                gTabTouchLongFired = NO;
                continue;  // the long press already switched
            }
            CGPoint end = [touch locationInView:nil];
            if (hypot(end.x - gTabTouchStart.x, end.y - gTabTouchStart.y) > 12 || touch.timestamp - gTabTouchAt > 0.5) continue;
            UIViewController* a = gANotifController;
            UINavigationController* navigation = a.navigationController;
            if (!gAVisible || !navigation) continue;
            gTabRetapClass = @"tap on the selection pill";
            @try {
                UNTabRetapToggles(navigation, NO);
            } @catch (__unused NSException* exception) {
            }
        } else if (touch == gTabTouch && touch.phase == UITouchPhaseCancelled) {
            gTabTouch = nil;
        }
    }
}

%group UnifiedNotifTabTouch

%hook UIWindow

- (void)sendEvent:(UIEvent*)event {
    if (event.type == UIEventTypeTouches && gAVisible && (gBBarItem || gFilterView)) {
        @try {
            UNTabTouches(event);
        } @catch (__unused NSException* exception) {
        }
    }
    %orig;
}

%end

%end

%group UnifiedNotifAvatarButton

// The tab roots' avatar bar button (private Swift class of TwitterDash, 12.44).
%hook _TtC11TwitterDash26TabRootAvatarBarButtonItem

- (void)didTapAvatar {
    if (UNAvatarTapToggles(self)) return;
    %orig;
}

%end

%end

%ctor {
    %init;
    // 7.3.233: a category method of X's (T1Twitter); only with the shape seen in 12.53.
    Class accountClass = objc_getClass("TFNTwitterAccount");
    Method applyCounts = accountClass ? class_getInstanceMethod(accountClass, NSSelectorFromString(@"_applyRemoteBadgeCountsWithNtab:dm:xchat:grokBot:total:date:")) : NULL;
    const char* applyTypes = applyCounts ? method_getTypeEncoding(applyCounts) : NULL;
    if (applyTypes && strcmp(applyTypes, "v64@0:8@16@24@32@40@48@56") == 0) {
        %init(UnifiedBServerCount);
        gBCountHooked = YES;
    }
    // Installed only when 12.44's class and method are there; without the
    // hook the avatar button is left alone (the title place is used).
    Class avatarItem = objc_getClass("_TtC11TwitterDash26TabRootAvatarBarButtonItem");
    if (avatarItem && class_getInstanceMethod(avatarItem, NSSelectorFromString(@"didTapAvatar")) != NULL) {
        %init(UnifiedNotifAvatarButton);
    } else {
        gAvatarBarFailed = YES;
    }
    Class tabNavigation = objc_getClass("T1TabNavigationController");
    if (tabNavigation && class_getInstanceMethod(tabNavigation, NSSelectorFromString(@"handleTabSelectionIfAlreadySelected")) != NULL) {
        %init(UnifiedNotifTabRetap);
    } else {
        gTabRetapNote = @"not hooked (no such method)";
    }
    %init(UnifiedNotifTabTouch);
    Method xnavTop = class_getInstanceMethod([UINavigationController class], NSSelectorFromString(@"xnav_scrollToTopAnimated:completion:"));
    const char* xnavTypes = xnavTop ? method_getTypeEncoding(xnavTop) : NULL;
    if (xnavTypes && strcmp(xnavTypes, "B28@0:8B16@?20") == 0) {
        %init(UnifiedNotifTabRetapXNav);
        gTabRetapNote = @"never called (xnav hook on)";
    } else {
        gTabRetapNote = [NSString stringWithFormat:@"xnav_scrollToTopAnimated:completion: not hooked (%s)", xnavTypes ?: "no such method"];
    }
    // Only where the class has the method itself (not just inherited).
    SEL retap = NSSelectorFromString(@"handleTabSelectionIfAlreadySelected");
    Method baseRetap = tabNavigation ? class_getInstanceMethod(tabNavigation, retap) : NULL;
    Class timelineNavigation = objc_getClass("T1TimelineNavigationController");
    Method timelineRetap = timelineNavigation ? class_getInstanceMethod(timelineNavigation, retap) : NULL;
    if (timelineRetap && timelineRetap != baseRetap) {
        %init(UnifiedNotifTabRetapTimeline);
    }
    Class guideNavigation = objc_getClass("T1GuideNavigationController");
    Method guideRetap = guideNavigation ? class_getInstanceMethod(guideNavigation, retap) : NULL;
    if (guideRetap && guideRetap != baseRetap) {
        %init(UnifiedNotifTabRetapGuide);
    }
    // Unified mode, the pair or the switch changed in settings (or from the
    // dock): what no longer holds is taken away. queue:nil, then main (a main
    // queue observer stalls the launch, see CLAUDE.md).
    [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
                                                      object:nil
                                                       queue:nil
                                                  usingBlock:^(__unused NSNotification* note) {
                                                      static BOOL queued;
                                                      if (queued || (!gBLive && !gBNotifController && !gFilterView && !gBBarItem)) return;
                                                      if (gFilterView || gBBarItem) UNUpdateBadgesSoon();
                                                      queued = YES;
                                                      dispatch_async(dispatch_get_main_queue(), ^{
                                                          queued = NO;
                                                          @try {
                                                              if (!UNActive()) {
                                                                  UNDeactivate(@"settings changed");
                                                              } else if (gBLive && !UNLiveValid()) {
                                                                  UNRemoveLive(@"settings changed");
                                                                  UNRefreshFilter();
                                                              }
                                                          } @catch (__unused NSException* exception) {
                                                          }
                                                      });
                                                  }];
}
