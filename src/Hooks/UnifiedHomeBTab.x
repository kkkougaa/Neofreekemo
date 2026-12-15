//
//  UnifiedHomeBTab.x
//  NeoFreeBird
//
//  7.3.218: while the A/B unified mode is active, the home tab bar has a real
//  tab of its own for B, the way a pinned list gets one ("추천 | 팔로우 중 |
//  B"). The user: "리스트 홈화면에 추가했을 때 처럼 아예 탭을 추가해달라고".
//  It has its own page, reached by a tap or a swipe: 7.3.219, a Following
//  list of X's own for B on B's own timeline, made the way 반반 보기 makes
//  its B half (UnifiedTimeline.x, NFBUnifiedMakeBHomePage). The Following tab
//  keeps its own view (mixed, or "B only" by the long press on the home tab)
//  and is never switched from here.
//
//  Why 7.3.217's tab never showed (shake dump: no bar ever seen): it answered
//  the tab bar's questions on LegacySegmentedViewController, but the tab bar
//  asks those through a Swift-only protocol (LegacySegmentedTabBarView's
//  dataSource ivar has no Objective-C type), which a hook never sees. X 12.48
//  (class-dump.yml): the segmented controller's own dataSource and delegate
//  are typed with Objective-C protocols, so what it asks the home container
//  goes through objc_msgSend and can be answered here:
//    _TtC32TwitterHomeFeatureImplementation35HomeTimelineContainerViewController
//      numberOfTabsIn:, segmentedViewController:pageViewControllerAtIndex:,
//      …:descriptorAtIndex:, …:isUnreadIndicatorTabAtIndex:,
//      …:isPrewarmableTabAtIndex:, …:menuForTabAtIndex:,
//      …:shouldSelectViewControllerAtIndex:, …:didTapTabAtIndex:,
//      …:didLongPressAtIndex:, …:willSelectViewController:atIndex:indexChanged:,
//      …:didSelectViewController:atIndex:previousIndex:trigger:,
//      …:didScrollToFractionalIndex:.
//  This is the same place X's pinned lists come from.
//
//  The B tab is always the last one (index = X's own count), so X's own
//  inserts and deletes of pinned lists keep their indexes. X's own code is
//  never asked about the B index: every question about it is answered here.
//
//  7.3.218 asked X's container for its Following page once more; on the
//  phone X handed back its one Following page, so the tab fell back to a page
//  that switched Following to "B only" (the user: not a switch, a page). That
//  fallback is gone: when B's list cannot be made, the page says so.
//
//  Safety net: a run that ends without going to the background while the B
//  tab is up counts once; after two such runs in a row the tab turns itself
//  off (kemo_unified_b_tab) and says so.

#import "HookHelpers.h"

extern BOOL NFBUnifiedIsActive(void);
extern void NFBUnifiedSetHomeViewB(BOOL bOnly);
extern NSString* NFBUnifiedBAccountName(void);
extern void NFBShowNotice(NSString* text);
extern UIViewController* NFBUnifiedMakeBHomePage(void);
extern NSString* NFBUnifiedBHomePageOwner(UIViewController* page);
extern NSString* NFBUnifiedVerifiedBID(void);
extern void NFBUnifiedWakeHomeList(UIViewController* list);

static NSString* const kBTabSetting = @"kemo_unified_b_tab";
static NSString* const kBTabLiveKey = @"kemo_unified_b_tab_live";
static NSString* const kBTabStrikesKey = @"kemo_unified_b_tab_strikes";
static const long long kFollowingIndex = 1;

static const void* kInstalledKey = &kInstalledKey;      // on the container: @YES / @NO, what it was loaded with
static const void* kOwnCountKey = &kOwnCountKey;        // on the container: X's own tab count
static const void* kBPageKey = &kBPageKey;              // on the container: the B page (strong)
static const void* kPlaceholderKey = &kPlaceholderKey;  // on a B page that could not be B's list
static const void* kPlaceholderBKey = &kPlaceholderBKey;  // on that page: the B it was for

static NSHashTable* gContainers;  // home containers this file has seen
static BOOL gAutoTurnedOff;
static NSMutableArray<NSString*>* gBTabLog;

static void BTabLog(NSString* line) {
    if (!gBTabLog) gBTabLog = [NSMutableArray array];
    NSDateFormatter* formatter = [NSDateFormatter new];
    formatter.dateFormat = @"HH:mm:ss";
    [gBTabLog addObject:[NSString stringWithFormat:@"%@ %@", [formatter stringFromDate:[NSDate date]], line]];
    while (gBTabLog.count > 12) [gBTabLog removeObjectAtIndex:0];
}

// MARK: - State

static BOOL BTabWanted(void) {
    if (![BHTSettings boolForKey:kBTabSetting]) return NO;
    if ([[[NSUserDefaults standardUserDefaults] objectForKey:@"kemo_unified_split"] boolValue]) return NO;  // 반반 보기 owns the Following page
    return NFBUnifiedIsActive();
}

static BOOL Installed(id container) {
    return container && [objc_getAssociatedObject(container, kInstalledKey) boolValue];
}

static long long OwnCount(id container) {
    return [objc_getAssociatedObject(container, kOwnCountKey) longLongValue];
}

static long long BIndex(id container) {
    return Installed(container) ? OwnCount(container) : -1;
}

static BOOL IsB(id container, long long index) {
    return Installed(container) && index == OwnCount(container);
}

// For UnifiedHomeSign.x. 7.3.218: the Following tab keeps its own view (and its
// "A+B / B만" tag), so the tag is never hidden for the B tab.
BOOL NFBUnifiedBTabShown(void) {
    return NO;
}

// UnifiedTimeline.x calls this when the Following view changes; the B tab
// does not depend on it any more.
void NFBUnifiedBTabViewChanged(void) {
}

static void MarkLive(BOOL live) {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults boolForKey:kBTabLiveKey] == live) return;
    [defaults setBool:live forKey:kBTabLiveKey];
}

static id Prop(id object, NSString* name) {
    SEL sel = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, sel);
}

static id SegmentedOf(id container) {
    if ([container isKindOfClass:[UIViewController class]]) {
        for (UIViewController* child in ((UIViewController*)container).childViewControllers) {
            if ([NSStringFromClass([child class]) hasSuffix:@"LegacySegmentedViewController"]) return child;
        }
    }
    return nil;
}

static long long SelectedIndexOf(id segmented) {
    if (![segmented respondsToSelector:@selector(selectedIndex)]) return -1;
    return ((long long (*)(id, SEL))objc_msgSend)(segmented, @selector(selectedIndex));
}

// MARK: - The B tab's descriptor

// For You's descriptor with B's name as its label. nil: use For You's as it is.
static id BDescriptorFrom(id forYou) {
    Class descriptorClass = objc_getClass("_TtC10TFNUISwift19LegacyTabDescriptor");
    Class slotClass = objc_getClass("_TtC10TFNUISwift13LegacyTabSlot");
    if (!forYou || !descriptorClass || !slotClass) return nil;
    // 7.3.218 gave up when For You's descriptor held more than its label, and
    // the phone showed "추천" on the B tab. Now the B tab's descriptor is its
    // own: B's name alone, with For You's colours (12.48 dump: props).
    SEL labelSel = NSSelectorFromString(@"label:persistsWhenDeselected:");
    SEL initSel = NSSelectorFromString(
        @"initWithLeadingAccessory:leadingMain:trailingMain:trailingAccessory:tabAccessibilityLabel:selectedColor:deselectedColor:highlightBarColor:");
    if (![slotClass respondsToSelector:labelSel] || ![descriptorClass instancesRespondToSelector:initSel]) return nil;
    NSString* name = NFBUnifiedBAccountName();  // 7.3.221: the account name, not the @ID
    if (name.length == 0) name = @"B";
    if (name.length > 14) name = [[name substringToIndex:13] stringByAppendingString:@"…"];
    @try {
        // 7.3.220: persistsWhenDeselected YES. With NO (7.3.219) the phone
        // showed the B tab's name only while the tab was selected.
        id slot = ((id (*)(id, SEL, id, BOOL))objc_msgSend)(slotClass, labelSel, name, YES);
        if (!slot) return nil;
        UIColor* selected = Prop(forYou, @"selectedColor") ?: [UIColor labelColor];
        UIColor* deselected = Prop(forYou, @"deselectedColor") ?: [UIColor secondaryLabelColor];
        UIColor* bar = Prop(forYou, @"highlightBarColor") ?: [UIColor systemBlueColor];
        id descriptor = [descriptorClass alloc];
        descriptor = ((id (*)(id, SEL, id, id, id, id, id, id, id, id))objc_msgSend)(descriptor, initSel, nil, slot, nil, nil, name,
                                                                                      selected, deselected, bar);
        BTabLog([NSString stringWithFormat:@"B tab label: %@", Prop(descriptor, @"firstLabelText") ?: @"?"]);
        return descriptor;
    } @catch (NSException* exception) {
        BTabLog([NSString stringWithFormat:@"descriptor threw %@", exception.name]);
        return nil;
    }
}

// MARK: - The fallback page

@interface NFBBTabPlaceholderController : UIViewController
@end

@implementation NFBBTabPlaceholderController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    UILabel* label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = [UIColor secondaryLabelColor];
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    label.text = @"B 계정 타임라인을 만들지 못했어요.\n흔들어서 나오는 덤프를 보내 주세요.";
    [self.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [label.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:32],
        [label.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-32],
    ]];
}
@end

// MARK: - Putting the tab in and taking it out

// The tab count changes only here, with X's own reload.
static void Sync(id container) {
    if (!objc_getAssociatedObject(container, kInstalledKey)) return;
    BOOL wanted = BTabWanted() && OwnCount(container) >= 2;
    id segmented = SegmentedOf(container);
    if (wanted && Installed(container)) {
        // B changed (or the page was the "could not" page and B is back): a new page.
        UIViewController* page = objc_getAssociatedObject(container, kBPageKey);
        NSString* bID = NFBUnifiedVerifiedBID();
        NSString* pageB = objc_getAssociatedObject(page, kPlaceholderKey) ? objc_getAssociatedObject(page, kPlaceholderBKey)
                                                                          : NFBUnifiedBHomePageOwner(page);
        BOOL stale = page && bID.length > 0 && ![pageB isEqualToString:bID];
        if (!stale || ![segmented respondsToSelector:@selector(reloadData)]) return;
        if (SelectedIndexOf(segmented) == BIndex(container)) return;  // not under the user's eyes
        objc_setAssociatedObject(container, kBPageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        BTabLog(@"B page dropped (B changed); made again on the next visit");
        @try {
            ((void (*)(id, SEL))objc_msgSend)(segmented, @selector(reloadData));
        } @catch (NSException* exception) {
            BTabLog([NSString stringWithFormat:@"reload threw %@", exception.name]);
        }
        return;
    }
    if (wanted == Installed(container)) return;
    if (!segmented || ![segmented respondsToSelector:@selector(reloadData)]) return;
    // Never leave the selection on a tab that is going away.
    if (!wanted && SelectedIndexOf(segmented) == BIndex(container) &&
        [segmented respondsToSelector:@selector(setSelectedIndex:animated:)]) {
        ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(segmented, @selector(setSelectedIndex:animated:), kFollowingIndex, NO);
    }
    objc_setAssociatedObject(container, kInstalledKey, @(wanted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!wanted) objc_setAssociatedObject(container, kBPageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BTabLog(wanted ? @"B tab put in" : @"B tab taken out");
    @try {
        ((void (*)(id, SEL))objc_msgSend)(segmented, @selector(reloadData));
    } @catch (NSException* exception) {
        BTabLog([NSString stringWithFormat:@"reload threw %@", exception.name]);
    }
    MarkLive(wanted && [UIApplication sharedApplication].applicationState == UIApplicationStateActive);
}

static BOOL gSyncQueued;

static void SyncAllSoon(void) {
    if (gSyncQueued) return;
    gSyncQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gSyncQueued = NO;
        @try {
            for (id container in [gContainers allObjects]) Sync(container);
        } @catch (NSException* exception) {
            BTabLog([NSString stringWithFormat:@"sync threw %@", exception.name]);
        }
    });
}

// The B page: B's own Following list, or a page that says it could not be made.
static UIViewController* BPage(id container) {
    UIViewController* page = objc_getAssociatedObject(container, kBPageKey);
    if (page) return page;
    @try {
        page = NFBUnifiedMakeBHomePage();
    } @catch (NSException* exception) {
        BTabLog([NSString stringWithFormat:@"making B's list threw %@", exception.name]);
        page = nil;
    }
    if (page) {
        BTabLog([NSString stringWithFormat:@"B page: B's own %@", NSStringFromClass([page class])]);
    } else {
        page = [NFBBTabPlaceholderController new];
        objc_setAssociatedObject(page, kPlaceholderKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(page, kPlaceholderBKey, NFBUnifiedVerifiedBID() ?: @"", OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        BTabLog(@"B page: B's list could not be made; the page says so");
    }
    objc_setAssociatedObject(container, kBPageKey, page, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return page;
}

// X tells its own pages they are in front from its didSelect; the B page is
// told here, and again once its view and stream have loaded.
static void WakeBPage(id container) {
    UIViewController* page = objc_getAssociatedObject(container, kBPageKey);
    if (!page || objc_getAssociatedObject(page, kPlaceholderKey)) return;
    NFBUnifiedWakeHomeList(page);
    for (NSNumber* delay in @[ @0.5, @2.0 ]) {
        __weak UIViewController* weakPage = page;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIViewController* later = weakPage;
            if (later.viewIfLoaded.window) NFBUnifiedWakeHomeList(later);
        });
    }
}

static void ScrollPageToTop(UIViewController* page) {
    __block UIScrollView* list = nil;
    UIView* root = page.viewIfLoaded;
    if (!root) return;
    EnumerateSubviewsRecursively(root, ^(UIView* view) {
        if (!list && ([view isKindOfClass:[UITableView class]] || [view isKindOfClass:[UICollectionView class]])) list = (UIScrollView*)view;
    });
    if (list) [list setContentOffset:CGPointMake(list.contentOffset.x, -list.adjustedContentInset.top) animated:YES];
}

// MARK: - Hooks

%hook _TtC32TwitterHomeFeatureImplementation35HomeTimelineContainerViewController

- (long long)numberOfTabsIn:(id)segmented {
    long long count = %orig;
    if (![NSThread isMainThread]) return count;
    objc_setAssociatedObject(self, kOwnCountKey, @(count), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!gContainers) gContainers = [NSHashTable weakObjectsHashTable];
    [gContainers addObject:self];
    if (!objc_getAssociatedObject(self, kInstalledKey)) {
        BOOL wanted = BTabWanted() && count >= 2;
        objc_setAssociatedObject(self, kInstalledKey, @(wanted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        BTabLog([NSString stringWithFormat:@"home asked for its tabs: X %lld, B tab %@", count, wanted ? @"in" : @"not wanted"]);
        if (wanted) MarkLive([UIApplication sharedApplication].applicationState == UIApplicationStateActive);
    }
    return Installed(self) ? count + 1 : count;
}

- (id)segmentedViewController:(id)segmented pageViewControllerAtIndex:(long long)index {
    if (IsB(self, index)) return BPage(self);
    return %orig;
}

- (id)segmentedViewController:(id)segmented descriptorAtIndex:(long long)index {
    if (IsB(self, index)) {
        id forYou = %orig(segmented, 0);
        return BDescriptorFrom(forYou) ?: forYou;
    }
    return %orig;
}

- (BOOL)segmentedViewController:(id)segmented isUnreadIndicatorTabAtIndex:(long long)index {
    if (IsB(self, index)) return NO;
    return %orig;
}

- (BOOL)segmentedViewController:(id)segmented isPrewarmableTabAtIndex:(long long)index {
    if (IsB(self, index)) return NO;
    return %orig;
}

- (id)segmentedViewController:(id)segmented menuForTabAtIndex:(long long)index {
    if (IsB(self, index)) return nil;
    return %orig;
}

- (BOOL)segmentedViewController:(id)segmented shouldSelectViewControllerAtIndex:(long long)index {
    if (IsB(self, index)) return YES;
    return %orig;
}

- (void)segmentedViewController:(id)segmented didTapTabAtIndex:(long long)index {
    if (IsB(self, index)) {
        UIViewController* page = objc_getAssociatedObject(self, kBPageKey);
        // A second tap on the B tab: to the top, as X does for its own tabs.
        if (page && SelectedIndexOf(segmented) == index) ScrollPageToTop(page);
        BTabLog(@"B tab tapped");
        return;
    }
    %orig;
}

- (void)segmentedViewController:(id)segmented didLongPressAtIndex:(long long)index {
    if (IsB(self, index)) return;
    %orig;
}

- (void)segmentedViewController:(id)segmented willSelectViewController:(id)page atIndex:(long long)index indexChanged:(BOOL)changed {
    if (IsB(self, index)) return;
    %orig;
}

- (void)segmentedViewController:(id)segmented
        didSelectViewController:(id)page
                        atIndex:(long long)index
                  previousIndex:(long long)previous
                        trigger:(long long)trigger {
    if (IsB(self, index)) {
        BTabLog([NSString stringWithFormat:@"B page shown (trigger %lld)", trigger]);
        WakeBPage(self);
        return;
    }
    // X only ever hears of its own tabs: coming from B counts as from Following.
    if (IsB(self, previous)) previous = kFollowingIndex;
    %orig(segmented, page, index, previous, trigger);
}

- (void)segmentedViewController:(id)segmented didScrollToFractionalIndex:(double)fraction {
    if (Installed(self)) {
        double last = (double)(OwnCount(self) - 1);
        if (fraction > last) fraction = last;
    }
    %orig(segmented, fraction);
}

%end

// MARK: - Safety net, setting changes

static void BTabLaunchCheck(void) {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    NSInteger strikes = [defaults integerForKey:kBTabStrikesKey];
    if ([defaults boolForKey:kBTabLiveKey]) {
        strikes++;
        if (strikes >= 2) {
            [defaults setBool:NO forKey:kBTabSetting];
            gAutoTurnedOff = YES;
            strikes = 0;
        }
    } else {
        strikes = 0;
    }
    [defaults setInteger:strikes forKey:kBTabStrikesKey];
    [defaults setBool:NO forKey:kBTabLiveKey];
}

NSString* NFBUnifiedBTabDebug(void) {
    NSMutableString* out = [NSMutableString string];
    [out appendFormat:@"B tab: setting %@, wanted %@, strikes %ld, auto-off %@\n", [BHTSettings boolForKey:kBTabSetting] ? @"on" : @"off",
                      BTabWanted() ? @"yes" : @"no", (long)[[NSUserDefaults standardUserDefaults] integerForKey:kBTabStrikesKey],
                      gAutoTurnedOff ? @"yes" : @"no"];
    for (id container in [gContainers allObjects]) {
        UIViewController* page = objc_getAssociatedObject(container, kBPageKey);
        id segmented = SegmentedOf(container);
        [out appendFormat:@"  home %p: installed %@, X tabs %lld, selected %lld, B page %@%@\n", container, Installed(container) ? @"yes" : @"no",
                          OwnCount(container), SelectedIndexOf(segmented), page ? NSStringFromClass([page class]) : @"-",
                          (page && objc_getAssociatedObject(page, kPlaceholderKey)) ? @" (fallback)" : @""];
    }
    if (gContainers.count == 0) [out appendString:@"  home never asked for its tabs\n"];
    for (NSString* line in gBTabLog) [out appendFormat:@"  %@\n", line];
    return out;
}

%ctor {
    BTabLaunchCheck();
    %init;
    NSNotificationCenter* center = [NSNotificationCenter defaultCenter];
    // Queue nil (CLAUDE.md): posted on the main thread.
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification
                        object:nil
                         queue:nil
                    usingBlock:^(__unused NSNotification* note) {
                        MarkLive(NO);
                        [[NSUserDefaults standardUserDefaults] setInteger:0 forKey:kBTabStrikesKey];
                    }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:nil
                    usingBlock:^(__unused NSNotification* note) {
                        if (gAutoTurnedOff) {
                            gAutoTurnedOff = NO;
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                NFBShowNotice(@"B 탭에서 앱이 두 번 꺼져서 B 탭을 껐어요. 설정 > 통합 계정에서 다시 켤 수 있어요.");
                            });
                        }
                        for (id container in [gContainers allObjects]) {
                            if (Installed(container)) {
                                MarkLive(YES);
                                break;
                            }
                        }
                    }];
    [center addObserverForName:NSUserDefaultsDidChangeNotification
                        object:nil
                         queue:nil
                    usingBlock:^(__unused NSNotification* note) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (gContainers.count) SyncAllSoon();
                        });
                    }];
}
