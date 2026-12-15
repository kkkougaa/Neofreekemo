//
//  UnifiedHomeBTab.x
//  NeoFreeBird
//
//  7.3.218: while the A/B unified mode is active, the home tab bar has a real
//  tab of its own for B, the way a pinned list gets one ("추천 | 팔로우 중 |
//  B"). The user: "리스트 홈화면에 추가했을 때 처럼 아예 탭을 추가해달라고".
//  It has its own page, reached by a tap or a swipe, and that page's list is
//  always "B only" (UnifiedTimeline.x, NFBUnifiedMarkBPage). The Following tab
//  keeps its own view (mixed, or "B only" by the long press on the home tab).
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
//  The B page is a second Following page: X's container is asked for its
//  Following page once more. If X hands back the very same controller (it
//  keeps one), that cannot be shown twice, so the B page is then an empty
//  page that turns Following to "B only" and goes there.
//
//  Safety net: a run that ends without going to the background while the B
//  tab is up counts once; after two such runs in a row the tab turns itself
//  off (kemo_unified_b_tab) and says so.

#import "HookHelpers.h"

extern BOOL NFBUnifiedIsActive(void);
extern void NFBUnifiedSetHomeViewB(BOOL bOnly);
extern NSString* NFBUnifiedBDisplayName(void);
extern void NFBShowNotice(NSString* text);
extern void NFBUnifiedMarkBPage(id page);

static NSString* const kBTabSetting = @"kemo_unified_b_tab";
static NSString* const kBTabLiveKey = @"kemo_unified_b_tab_live";
static NSString* const kBTabStrikesKey = @"kemo_unified_b_tab_strikes";
static const long long kFollowingIndex = 1;

static const void* kInstalledKey = &kInstalledKey;      // on the container: @YES / @NO, what it was loaded with
static const void* kOwnCountKey = &kOwnCountKey;        // on the container: X's own tab count
static const void* kBPageKey = &kBPageKey;              // on the container: the B page (strong)
static const void* kFollowPageKey = &kFollowPageKey;    // on the container: X's Following page (weak box)
static const void* kPlaceholderKey = &kPlaceholderKey;  // on a B page that is only the fallback

static NSHashTable* gContainers;  // home containers this file has seen
static BOOL gAutoTurnedOff;
static NSMutableArray<NSString*>* gBTabLog;

@interface NFBBTabWeakBox : NSObject
@property (nonatomic, weak) id object;
@end
@implementation NFBBTabWeakBox
@end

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
    id main = Prop(forYou, @"leadingMain");
    // Only For You's usual shape: the label alone, in leadingMain.
    if (!main || Prop(forYou, @"trailingMain") || Prop(forYou, @"leadingAccessory") || Prop(forYou, @"trailingAccessory")) {
        BTabLog(@"For You's descriptor has another shape; B tab shows For You's label");
        return nil;
    }
    SEL labelSel = NSSelectorFromString(@"label:persistsWhenDeselected:");
    SEL initSel = NSSelectorFromString(
        @"initWithLeadingAccessory:leadingMain:trailingMain:trailingAccessory:tabAccessibilityLabel:selectedColor:deselectedColor:highlightBarColor:");
    if (![slotClass respondsToSelector:labelSel] || ![descriptorClass instancesRespondToSelector:initSel]) return nil;
    NSString* name = NFBUnifiedBDisplayName();
    if (name.length == 0) name = @"B";
    if (name.length > 14) name = [[name substringToIndex:13] stringByAppendingString:@"…"];
    @try {
        id slot = ((id (*)(id, SEL, id, BOOL))objc_msgSend)(slotClass, labelSel, name, NO);
        if (!slot) return nil;
        id descriptor = [descriptorClass alloc];
        descriptor = ((id (*)(id, SEL, id, id, id, id, id, id, id, id))objc_msgSend)(
            descriptor, initSel, nil, slot, nil, nil, name, Prop(forYou, @"selectedColor"), Prop(forYou, @"deselectedColor"),
            Prop(forYou, @"highlightBarColor"));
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
}
@end

// MARK: - Putting the tab in and taking it out

// The tab count changes only here, with X's own reload.
static void Sync(id container) {
    if (!objc_getAssociatedObject(container, kInstalledKey)) return;
    BOOL wanted = BTabWanted() && OwnCount(container) >= 2;
    if (wanted == Installed(container)) return;
    id segmented = SegmentedOf(container);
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

// The B page: X's Following page made once more, or the fallback.
static UIViewController* BPage(id container, id (^xPage)(long long)) {
    UIViewController* page = objc_getAssociatedObject(container, kBPageKey);
    if (page) return page;
    UIViewController* following = ((NFBBTabWeakBox*)objc_getAssociatedObject(container, kFollowPageKey)).object;
    id made = nil;
    @try {
        made = xPage(kFollowingIndex);
        if (made && !following) {
            // Not seen yet: does X keep one Following page and hand it back?
            id again = xPage(kFollowingIndex);
            if (again == made) following = made;
        }
    } @catch (NSException* exception) {
        BTabLog([NSString stringWithFormat:@"asking for a Following page threw %@", exception.name]);
        made = nil;
    }
    if ([made isKindOfClass:[UIViewController class]] && made != following && !((UIViewController*)made).parentViewController) {
        page = made;
        BTabLog([NSString stringWithFormat:@"B page: a second %@", NSStringFromClass([made class])]);
    } else {
        page = [NFBBTabPlaceholderController new];
        objc_setAssociatedObject(page, kPlaceholderKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        BTabLog(made ? @"B page: X gave its one Following page back; fallback (goes to Following, B only)"
                     : @"B page: X gave no page; fallback (goes to Following, B only)");
    }
    NFBUnifiedMarkBPage(page);
    objc_setAssociatedObject(container, kBPageKey, page, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return page;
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

// The fallback page was reached: Following, as "B only".
static void LeaveFallback(id container) {
    UIViewController* page = objc_getAssociatedObject(container, kBPageKey);
    if (!page || !objc_getAssociatedObject(page, kPlaceholderKey)) return;
    NFBUnifiedSetHomeViewB(YES);
    id segmented = SegmentedOf(container);
    if ([segmented respondsToSelector:@selector(setSelectedIndex:animated:)]) {
        ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(segmented, @selector(setSelectedIndex:animated:), kFollowingIndex, YES);
    }
    BTabLog(@"fallback page reached: Following, B only");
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
    if (IsB(self, index)) {
        return BPage(self, ^id(long long i) {
            return %orig(segmented, i);
        });
    }
    id page = %orig;
    if (index == kFollowingIndex && [page isKindOfClass:[UIViewController class]] && page != objc_getAssociatedObject(self, kBPageKey)) {
        NFBBTabWeakBox* box = [NFBBTabWeakBox new];
        box.object = page;
        objc_setAssociatedObject(self, kFollowPageKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return page;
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
        __weak id weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            id container = weakSelf;
            if (container) LeaveFallback(container);
        });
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
