//
//  UnifiedBDMWeb.x
//  NeoFreeBird
//
//  7.3.218: B's DMs without switching accounts, on the web.
//
//  X's own DM screens (XChat) all hang off one process-wide session (see
//  UnifiedDM.x), so B's chats cannot be opened natively next to A's. Instead
//  this opens X's own in-app web view (T1WebViewController) on x.com's
//  messages page as B:
//
//  - The web view is created for B's account with shouldAuthenticate YES, so
//    X signs it in through its own native bridge with B's token. If B logged
//    in by cookies, WebCreateTweet.x seeds B's saved cookie pair instead.
//  - Its WKWebView never uses the app's shared web data store: the
//    configuration gets a fresh non-persistent store, so B's web cookies stay
//    in that one screen and are thrown away when it closes. A's web session
//    (the default store, WebSession.m's saved A cookies) is never touched.
//  - Links inside it stay in the web view, so nothing hands a messages link
//    to X's native chat (which is A's).
//
//  Entry points: 7.3.219, B's picture on the Messages tab's top bar
//  (UnifiedBDMInboxButton.x; the long press on home is gone), and the B row of the profile DM sheet (UnifiedDM.x),
//  which opens a new message to that person. Setting: kemo_unified_b_dm_web.
//
//  7.3.224: with kemo_unified_b_dm_keep on, closing the screen only hides it.
//  The same controller (and so the same non-persistent store, still apart from
//  A's) is kept while the app runs and shown again on the next open, so B stays
//  signed in and the page does not load again. It is thrown away when B changes,
//  the setting goes off, memory runs low, or its web content process died.
//

#import "HookHelpers.h"
#import "../Core/NFBHaptics.h"

extern BOOL NFBUnifiedDockPair(id* outA, id* outB);
extern void NFBShowNotice(NSString* text);

static NSString* const kBDMWebSetting = @"kemo_unified_b_dm_web";
static const void* kBDMWebKey = &kBDMWebKey;
static const void* kBDMUnsafeKey = &kBDMUnsafeKey;
static const void* kBDMSeparateKey = &kBDMSeparateKey;  // updateConfiguration: left a separate store
static NSString* const kBDMKeepSetting = @"kemo_unified_b_dm_keep";
static NSMutableArray<NSString*>* gBDMLog;
// The kept screen and the B account ID it was made for.
static UINavigationController* gBDMKeptNav;
static NSString* gBDMKeptOwner;

static void BDMLog(NSString* line) {
    if (!gBDMLog) gBDMLog = [NSMutableArray array];
    NSDateFormatter* formatter = [NSDateFormatter new];
    formatter.dateFormat = @"HH:mm:ss";
    [gBDMLog addObject:[NSString stringWithFormat:@"%@ %@", [formatter stringFromDate:[NSDate date]], line]];
    if (gBDMLog.count > 30) [gBDMLog removeObjectAtIndex:0];
}

BOOL NFBUnifiedBDMWebEnabled(void) {
    if (![BHTSettings boolForKey:kBDMWebSetting]) return NO;
    return NFBUnifiedDockPair(NULL, NULL);
}

static BOOL BDMIsOurs(id controller) {
    return controller && objc_getAssociatedObject(controller, kBDMWebKey) != nil;
}

static NSString* BDMCurrentBID(void) {
    return [[NSUserDefaults standardUserDefaults] stringForKey:@"kemo_unified_b_id"];
}

static void BDMDropKept(NSString* reason) {
    if (!gBDMKeptNav) return;
    UINavigationController* nav = gBDMKeptNav;
    gBDMKeptNav = nil;
    gBDMKeptOwner = nil;
    if (nav.presentingViewController) {
        [nav.presentingViewController dismissViewControllerAnimated:NO completion:nil];
    }
    BDMLog([NSString stringWithFormat:@"kept screen dropped: %@", reason]);
}

static WKWebView* BDMWebViewOf(UIViewController* controller) {
    if (![controller respondsToSelector:@selector(webView)]) return nil;
    id webView = [(T1WebViewController*)controller webView];
    return [webView isKindOfClass:[WKWebView class]] ? webView : nil;
}

// The kept screen, only while it is still safe and still B's.
static UINavigationController* BDMUsableKept(void) {
    if (!gBDMKeptNav) return nil;
    if (![BHTSettings boolForKey:kBDMKeepSetting]) {
        BDMDropKept(@"setting off");
        return nil;
    }
    NSString* bID = BDMCurrentBID();
    if (bID.length == 0 || ![bID isEqualToString:gBDMKeptOwner]) {
        BDMDropKept(@"B changed");
        return nil;
    }
    UIViewController* web = gBDMKeptNav.viewControllers.firstObject;
    if (!BDMIsOurs(web) || objc_getAssociatedObject(web, kBDMUnsafeKey)) {
        BDMDropKept(@"not a safe B screen");
        return nil;
    }
    WKWebView* webView = BDMWebViewOf(web);
    if (!webView || webView.configuration.websiteDataStore.isPersistent) {
        BDMDropKept(@"web view missing or on the shared store");
        return nil;
    }
    // A dead web content process leaves an empty page with no URL.
    if (!webView.URL) {
        BDMDropKept(@"page gone");
        return nil;
    }
    return gBDMKeptNav;
}

// recipientID nil: B's message list. Otherwise a new message to that user.
BOOL NFBUnifiedOpenBDMWeb(NSString* recipientID) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ NFBUnifiedOpenBDMWeb(recipientID); });
        return YES;
    }
    if (![BHTSettings boolForKey:kBDMWebSetting]) {
        BDMLog(@"not opened: setting off");
        return NO;
    }
    id a = nil;
    id b = nil;
    if (!NFBUnifiedDockPair(&a, &b) || !b) {
        BDMLog(@"not opened: no A/B pair");
        NFBShowNotice(@"B 계정을 찾지 못해서 DM을 열지 않았어요");
        return NO;
    }

    NSString* urlString = @"https://x.com/messages";
    if (recipientID.length > 0) {
        NSCharacterSet* digits = [NSCharacterSet decimalDigitCharacterSet];
        if ([recipientID rangeOfCharacterFromSet:digits.invertedSet].location != NSNotFound) {
            BDMLog(@"not opened: recipient is not a user ID");
            return NO;
        }
        urlString = [NSString stringWithFormat:@"https://x.com/messages/compose?recipient_id=%@", recipientID];
    }
    NSURL* url = [NSURL URLWithString:urlString];

    Class webClass = (Class)objc_getClass("T1WebViewController");
    SEL initSel = @selector(initWithRootURL:account:shouldAuthenticate:shouldPresentAsNativePage:
                            sourceStatus:scribeComponent:scribeParameters:);
    if (!url || !webClass || ![webClass instancesRespondToSelector:initSel]) {
        BDMLog(@"not opened: no T1WebViewController");
        NFBShowNotice(@"이 X 버전에서는 B DM 웹 화면을 열 수 없어요");
        return NO;
    }
    UIViewController* presenter = topMostController();
    if (!presenter) {
        BDMLog(@"not opened: nothing to present from");
        return NO;
    }

    UINavigationController* kept = BDMUsableKept();
    if (kept) {
        UIViewController* keptWeb = kept.viewControllers.firstObject;
        if (recipientID.length > 0) {
            if (kept.viewControllers.count > 1) [kept popToRootViewControllerAnimated:NO];
            [BDMWebViewOf(keptWeb) loadRequest:[NSURLRequest requestWithURL:url]];
        }
        if (kept.presentingViewController) {
            BDMLog(@"kept screen already showing");
            return YES;
        }
        if (presenter == kept || presenter.navigationController == kept) {
            return YES;
        }
        NFBHapticTap();
        [presenter presentViewController:kept animated:YES completion:nil];
        BDMLog([NSString stringWithFormat:@"kept screen shown again (%@)", recipientID.length ? @"compose" : @"as left"]);
        return YES;
    }

    T1WebViewController* web = [webClass alloc];
    // Mark before init: the configuration can be asked for during init.
    objc_setAssociatedObject(web, kBDMWebKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    web = [web initWithRootURL:url
                       account:b
            shouldAuthenticate:YES
     shouldPresentAsNativePage:NO
                  sourceStatus:nil
               scribeComponent:nil
              scribeParameters:nil];
    if (!web) {
        BDMLog(@"not opened: init returned nil");
        return NO;
    }
    objc_setAssociatedObject(web, kBDMWebKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    Class navClass = NSClassFromString(@"T1WebNavigationController")
                         ?: (Class)objc_getClass("TFNNavigationController")
                            ?
                            : UINavigationController.class;
    UINavigationController* nav = [[navClass alloc] initWithRootViewController:web];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    if ([BHTSettings boolForKey:kBDMKeepSetting] && BDMCurrentBID().length > 0) {
        BDMDropKept(@"replaced");
        gBDMKeptNav = nav;
        gBDMKeptOwner = BDMCurrentBID();
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            [[NSNotificationCenter defaultCenter]
                addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                            object:nil
                             queue:nil
                        usingBlock:^(NSNotification* note) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                // A screen on show stays; a hidden one goes.
                                if (gBDMKeptNav && !gBDMKeptNav.presentingViewController) BDMDropKept(@"memory warning");
                            });
                        }];
        });
    }
    NFBHapticTap();
    [presenter presentViewController:nav animated:YES completion:nil];
    BDMLog([NSString stringWithFormat:@"opened %@ as B (%@)", recipientID.length ? @"compose" : @"messages",
                                      NSStringFromClass([web class])]);
    return YES;
}

NSString* NFBUnifiedBDMWebDebugText(void) {
    NSMutableString* out = [NSMutableString string];
    [out appendFormat:@"B DM web: setting %@, pair %@, keep %@, kept %@\n",
                      [BHTSettings boolForKey:kBDMWebSetting] ? @"on" : @"off",
                      NFBUnifiedDockPair(NULL, NULL) ? @"yes" : @"no",
                      [BHTSettings boolForKey:kBDMKeepSetting] ? @"on" : @"off",
                      gBDMKeptNav ? (gBDMKeptNav.presentingViewController ? @"showing" : @"hidden") : @"none"];
    for (NSString* line in gBDMLog) [out appendFormat:@"%@\n", line];
    return out;
}

%hook T1WebViewController

// Runs from -loadView with the configuration the web view is made with. Other
// hooks (WebCreateTweet.x) may already have put a seeded non-persistent store
// in; a persistent one (the shared default) is replaced with a fresh one.
- (id)updateConfiguration:(id)configuration {
    id result = %orig;
    if (!BDMIsOurs(self)) return result;
    WKWebViewConfiguration* config =
        [result isKindOfClass:[WKWebViewConfiguration class]] ? result : configuration;
    if (![config isKindOfClass:[WKWebViewConfiguration class]]) {
        BDMLog(@"configuration not found");
        return result;
    }
    if (config.websiteDataStore.isPersistent) {
        config.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];
        BDMLog(@"web data store: fresh, kept apart from A");
    } else {
        BDMLog(@"web data store: already separate");
    }
    objc_setAssociatedObject(self, kBDMSeparateKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return result;
}

- (BOOL)doesURLResultTypeOpenInWebview:(long long)resultType {
    if (BDMIsOurs(self)) return YES;
    return %orig;
}

// Backstop: if the web view still ended up on the shared (persistent) store,
// the screen never loads anything and closes, so B's cookies cannot reach A's.
- (void)loadView {
    %orig;
    if (!BDMIsOurs(self)) return;
    WKWebView* webView = [self respondsToSelector:@selector(webView)] ? [self webView] : nil;
    if ([webView isKindOfClass:[WKWebView class]]) {
        if (!webView.configuration.websiteDataStore.isPersistent) {
            BDMLog(@"check: web view is on a separate store");
            return;
        }
    } else if (objc_getAssociatedObject(self, kBDMSeparateKey)) {
        // The web view is made later, from the configuration we already changed.
        BDMLog(@"check: no web view yet, configuration is separate");
        return;
    }
    objc_setAssociatedObject(self, kBDMUnsafeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (gBDMKeptNav && gBDMKeptNav.viewControllers.firstObject == (UIViewController*)self) {
        gBDMKeptNav = nil;
        gBDMKeptOwner = nil;
    }
    BDMLog([NSString stringWithFormat:@"check failed: %@ on the shared store, closing", webView ? @"web view" : @"no web view"]);
}

- (void)viewDidLoad {
    if (!objc_getAssociatedObject(self, kBDMUnsafeKey)) {
        %orig;
        return;
    }
    // X's own setup (which starts the load) is skipped on purpose.
    __weak UIViewController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController* controller = weakSelf;
        UIViewController* presented = controller.navigationController ?: controller;
        [presented.presentingViewController dismissViewControllerAnimated:YES completion:nil];
        NFBShowNotice(@"A 계정과 분리하지 못해서 B DM 웹 화면을 닫았어요");
    });
}

%end
