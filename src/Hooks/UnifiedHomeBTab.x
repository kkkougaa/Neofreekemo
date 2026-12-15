//
//  UnifiedHomeBTab.x
//  NeoFreeBird
//
//  7.3.217: while the A/B unified mode is active, the home tab bar gets one
//  more tab, named after B, after Following ("추천 | 팔로우 중 | B"). The user:
//  "팔로우중 오른쪽에 아예 탭이 하나 더 생겨서 거기에서 B계정만 보는 방식".
//
//  The B tab has no page of its own. A tap on it turns the Following page to
//  "B only" (UnifiedTimeline.x's kHomeViewKey 2, the same view as the long
//  press on the home pill, which stays) and goes to the Following page; a tap
//  on Following goes back to "A and B mixed". While "B only" is on, the bar's
//  underline and the tab colours show the B tab as the selected one.
//
//  X 12.48 (class-dump.yml):
//    _TtC10TFNUISwift29LegacySegmentedViewController, the tab bar's data source
//    and delegate: numberOfTabsIn:, tabBarView:descriptorAtIndex:,
//    tabBarView:tabGroupAtIndex:, tabBarView:menuForTabAtIndex:,
//    tabBarView:isUnreadIndicatorTabAt:, tabBarView:shouldSelectTabAt:,
//    tabBarView:didSelectTabAt:, tabBarView:didLongPressTabAt:,
//    fractionalSelectedIndex, selectedIndex, setSelectedIndex:animated:,
//    reloadTabBar, dataSource, tabBarView.
//    _TtC10TFNUISwift25LegacySegmentedTabBarView: a UICollectionView inside,
//    collectionView:didSelectItemAtIndexPath:, collectionView:cellForItemAtIndexPath:.
//    _TtC10TFNUISwift31LegacySegmentedHighlightBarView: the underline.
//    _TtC10TFNUISwift19LegacyTabDescriptor initWithLeadingAccessory:leadingMain:
//    trailingMain:trailingAccessory:tabAccessibilityLabel:selectedColor:
//    deselectedColor:highlightBarColor:, its colour properties;
//    _TtC10TFNUISwift13LegacyTabSlot +label:persistsWhenDeselected:.
//
//  Calls from the view controller to the tab bar are Swift calls that a hook
//  does not see, so the bar is only told about the extra tab through its data
//  source; the underline and the colours are put right after X sets them.
//
//  The B tab is always the last tab (index = X's own tab count): X's own
//  inserts and deletes of pinned-list tabs then stay consistent with it. With
//  no pinned lists shown it is right after Following. A bar keeps the tab
//  count it was loaded with until this file reloads it (Sync).
//
//  Safety net: a run that ends without going to the background while the B
//  tab is up counts once; after two such runs in a row the tab turns itself
//  off (kemo_unified_b_tab) and says so.

#import "HookHelpers.h"

extern BOOL NFBUnifiedIsActive(void);
extern BOOL NFBUnifiedHomeViewIsB(void);
extern void NFBUnifiedSetHomeViewB(BOOL bOnly);
extern NSString* NFBUnifiedBDisplayName(void);
extern void NFBShowNotice(NSString* text);
extern void NFBUnifiedHomeSignViewChanged(void);

static NSString* const kBTabSetting = @"kemo_unified_b_tab";
static NSString* const kBTabLiveKey = @"kemo_unified_b_tab_live";
static NSString* const kBTabStrikesKey = @"kemo_unified_b_tab_strikes";

static const void* kInstalledKey = &kInstalledKey;   // on the bar: @YES / @NO, the count it was loaded with
static const void* kOwnCountKey = &kOwnCountKey;     // on the bar: X's own tab count
static const void* kOwnerKey = &kOwnerKey;           // on the bar: its view controller (weak box)
static const void* kRawFrameKey = &kRawFrameKey;     // on the underline: the frame X last gave it

static NSHashTable* gBars;  // home tab bars this file has seen
static BOOL gAutoTurnedOff;
static NSString* gBTabNote = @"-";

@interface NFBWeakBox : NSObject
@property (nonatomic, weak) id object;
@end
@implementation NFBWeakBox
@end

// MARK: - State

static BOOL IsHomeSegmented(id segmented) {
    if (![segmented respondsToSelector:@selector(dataSource)]) return NO;
    id source = ((id (*)(id, SEL))objc_msgSend)(segmented, @selector(dataSource));
    Class home = objc_getClass("_TtC32TwitterHomeFeatureImplementation35HomeTimelineContainerViewController");
    return home && [source isKindOfClass:home];
}

static BOOL BTabWanted(void) {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    if (![BHTSettings boolForKey:kBTabSetting]) return NO;
    if ([[defaults objectForKey:@"kemo_unified_split"] boolValue]) return NO;  // 반반 보기 owns the Following page
    return NFBUnifiedIsActive();
}

static BOOL BarInstalled(id bar) {
    return bar && [objc_getAssociatedObject(bar, kInstalledKey) boolValue];
}

static NSInteger OwnCount(id bar) {
    return [objc_getAssociatedObject(bar, kOwnCountKey) integerValue];
}

static NSInteger BIndex(id bar) {
    return BarInstalled(bar) ? OwnCount(bar) : NSNotFound;
}

static id OwnerOf(id bar) {
    return ((NFBWeakBox*)objc_getAssociatedObject(bar, kOwnerKey)).object;
}

static id BarOf(id segmented) {
    if (![segmented respondsToSelector:@selector(tabBarView)]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(segmented, @selector(tabBarView));
}

// Showing "B only" in a bar that has the B tab.
static BOOL ShowsB(id bar) {
    return BarInstalled(bar) && NFBUnifiedHomeViewIsB();
}

// For UnifiedHomeSign.x: the "A+B / B만" tag is not needed while the tab says it.
BOOL NFBUnifiedBTabShown(void) {
    if (![NSThread isMainThread]) return NO;
    for (UIView* bar in [gBars allObjects]) {
        if (bar.window && BarInstalled(bar)) return YES;
    }
    return NO;
}

static void MarkLive(BOOL live) {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults boolForKey:kBTabLiveKey] == live) return;
    [defaults setBool:live forKey:kBTabLiveKey];
}

// MARK: - The B tab's descriptor

static UIColor* gSelectedColor;
static UIColor* gDeselectedColor;

static id Prop(id object, NSString* name) {
    SEL sel = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, sel);
}

// For You's descriptor with B's name as its label. nil: use For You's as it is.
static id BDescriptorFrom(id forYou) {
    Class descriptorClass = objc_getClass("_TtC10TFNUISwift19LegacyTabDescriptor");
    Class slotClass = objc_getClass("_TtC10TFNUISwift13LegacyTabSlot");
    if (!forYou || !descriptorClass || !slotClass) return nil;
    UIColor* selected = Prop(forYou, @"selectedColor");
    UIColor* deselected = Prop(forYou, @"deselectedColor");
    if ([selected isKindOfClass:[UIColor class]]) gSelectedColor = selected;
    if ([deselected isKindOfClass:[UIColor class]]) gDeselectedColor = deselected;
    id main = Prop(forYou, @"leadingMain");
    // Only For You's usual shape: the label alone, in leadingMain.
    if (!main || Prop(forYou, @"trailingMain") || Prop(forYou, @"leadingAccessory") || Prop(forYou, @"trailingAccessory")) {
        gBTabNote = @"For You's descriptor has another shape; B tab shows For You's label";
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
            descriptor, initSel, nil, slot, nil, nil, name, selected, deselected, Prop(forYou, @"highlightBarColor"));
        NSString* check = Prop(descriptor, @"firstLabelText");
        if (check && ![check isEqualToString:name]) {
            gBTabNote = [NSString stringWithFormat:@"made descriptor reads \"%@\"", check];
        }
        return descriptor;
    } @catch (NSException* exception) {
        gBTabNote = [NSString stringWithFormat:@"descriptor threw %@", exception.name];
        return nil;
    }
}

// MARK: - Underline and colours

static UICollectionView* CollectionOf(UIView* bar) {
    __block UICollectionView* found = nil;
    EnumerateSubviewsRecursively(bar, ^(UIView* view) {
        if (!found && [view isKindOfClass:[UICollectionView class]]) found = (UICollectionView*)view;
    });
    return found;
}

static UIView* UnderlineOf(UIView* bar) {
    __block UIView* found = nil;
    EnumerateSubviewsRecursively(bar, ^(UIView* view) {
        if (!found && [NSStringFromClass([view class]) hasSuffix:@"LegacySegmentedHighlightBarView"]) found = view;
    });
    return found;
}

static UIView* BarAbove(UIView* view) {
    for (UIView* cursor = view.superview; cursor; cursor = cursor.superview) {
        if ([NSStringFromClass([cursor class]) hasSuffix:@"LegacySegmentedTabBarView"]) return cursor;
    }
    return nil;
}

// Where X's own fractional index f sits once "B only" puts Following's place at
// the B tab: page 1 is drawn at the B tab, every other page where it is.
static CGFloat VisualIndex(id bar, CGFloat f) {
    NSInteger b = BIndex(bar);
    if (b == NSNotFound || !NFBUnifiedHomeViewIsB()) return f;
    NSInteger low = (NSInteger)floor(f);
    NSInteger high = (NSInteger)ceil(f);
    CGFloat t = f - low;
    CGFloat pLow = low == 1 ? b : low;
    CGFloat pHigh = high == 1 ? b : high;
    return pLow + (pHigh - pLow) * t;
}

static CGFloat FractionalOf(id segmented) {
    if (![segmented respondsToSelector:@selector(fractionalSelectedIndex)]) return 0;
    return ((double (*)(id, SEL))objc_msgSend)(segmented, @selector(fractionalSelectedIndex));
}

// Cell i's frame in `space`, or CGRectNull.
static CGRect CellFrame(UICollectionView* list, NSInteger i, UIView* space) {
    if (!list || i < 0 || i >= [list numberOfItemsInSection:0]) return CGRectNull;
    UICollectionViewLayoutAttributes* attributes =
        [list layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:i inSection:0]];
    if (!attributes) return CGRectNull;
    return [list convertRect:attributes.frame toView:space];
}

static BOOL Lerp(UICollectionView* list, CGFloat x, UIView* space, CGFloat* mid, CGFloat* width) {
    NSInteger low = (NSInteger)floor(x);
    NSInteger high = (NSInteger)ceil(x);
    CGRect a = CellFrame(list, low, space);
    CGRect b = CellFrame(list, high, space);
    if (CGRectIsNull(a) || CGRectIsNull(b)) return NO;
    CGFloat t = x - low;
    *mid = CGRectGetMidX(a) + (CGRectGetMidX(b) - CGRectGetMidX(a)) * t;
    *width = a.size.width + (b.size.width - a.size.width) * t;
    return YES;
}

// X put the underline at `frame` for its own index; move it to the B tab's.
static CGRect MappedUnderline(UIView* underline, CGRect frame) {
    UIView* bar = BarAbove(underline);
    if (!ShowsB(bar) || !underline.superview) return frame;
    id segmented = OwnerOf(bar);
    if (!segmented) return frame;
    CGFloat f = FractionalOf(segmented);
    CGFloat v = VisualIndex(bar, f);
    if (fabs(v - f) < 0.001) return frame;
    UICollectionView* list = CollectionOf(bar);
    CGFloat fromMid, fromWidth, toMid, toWidth;
    if (!Lerp(list, f, underline.superview, &fromMid, &fromWidth) || !Lerp(list, v, underline.superview, &toMid, &toWidth)) {
        return frame;
    }
    CGFloat extra = frame.size.width - fromWidth;  // X's underline against the cell's width
    CGFloat width = MAX(4, toWidth + extra);
    CGFloat offset = CGRectGetMidX(frame) - fromMid;
    frame.origin.x = toMid + offset - width / 2;
    frame.size.width = width;
    return frame;
}

static UIColor* Blend(UIColor* a, UIColor* b, CGFloat t, UITraitCollection* traits) {
    if (traits) {
        a = [a resolvedColorWithTraitCollection:traits];
        b = [b resolvedColorWithTraitCollection:traits];
    }
    CGFloat ar, ag, ab, aa, br, bg, bb, ba;
    if (![a getRed:&ar green:&ag blue:&ab alpha:&aa] || ![b getRed:&br green:&bg blue:&bb alpha:&ba]) return t < 0.5 ? a : b;
    return [UIColor colorWithRed:ar + (br - ar) * t green:ag + (bg - ag) * t blue:ab + (bb - ab) * t alpha:aa + (ba - aa) * t];
}

static void ColorCells(UIView* bar) {
    id segmented = OwnerOf(bar);
    UICollectionView* list = CollectionOf(bar);
    if (!segmented || !list || !gSelectedColor || !gDeselectedColor) return;
    CGFloat v = VisualIndex(bar, FractionalOf(segmented));
    NSInteger count = [list numberOfItemsInSection:0];
    for (NSInteger i = 0; i < count; i++) {
        UICollectionViewCell* cell = [list cellForItemAtIndexPath:[NSIndexPath indexPathForItem:i inSection:0]];
        if (!cell) continue;
        CGFloat lit = MAX(0, 1 - fabs(v - i));
        UIColor* color = Blend(gDeselectedColor, gSelectedColor, lit, bar.traitCollection);
        EnumerateSubviewsRecursively(cell.contentView, ^(UIView* view) {
            if ([view isKindOfClass:[UILabel class]]) ((UILabel*)view).textColor = color;
        });
    }
}

// The underline and the colours as "B only" wants them. Mixed: X's own.
static void Refresh(UIView* bar, BOOL animated) {
    if (!BarInstalled(bar)) return;
    UIView* underline = UnderlineOf(bar);
    NSValue* raw = objc_getAssociatedObject(underline, kRawFrameKey);
    if (underline && raw) {
        void (^move)(void) = ^{
            [underline setFrame:raw.CGRectValue];  // goes through MappedUnderline
        };
        if (animated) {
            [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:move completion:nil];
        } else {
            move();
        }
    }
    // Mixed after "B only": X does not colour the tabs again by itself.
    ColorCells(bar);
}

static BOOL gRefreshQueued;

static void RefreshAllSoon(void) {
    if (gRefreshQueued) return;
    gRefreshQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gRefreshQueued = NO;
        @try {
            for (UIView* bar in [gBars allObjects]) {
                if (bar.window && BarInstalled(bar)) ColorCells(bar);
            }
        } @catch (__unused NSException* exception) {
        }
    });
}

// MARK: - Putting the tab in and taking it out

// The bar's tab count changes only here, with X's own reload of the bar.
static void Sync(id segmented) {
    UIView* bar = BarOf(segmented);
    if (!bar || !objc_getAssociatedObject(bar, kInstalledKey)) return;
    BOOL wanted = BTabWanted();
    if (wanted == BarInstalled(bar)) return;
    if (![segmented respondsToSelector:@selector(reloadTabBar)]) return;
    objc_setAssociatedObject(bar, kInstalledKey, @(wanted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gBTabNote = wanted ? @"B tab put in" : @"B tab taken out";
    ((void (*)(id, SEL))objc_msgSend)(segmented, @selector(reloadTabBar));
    MarkLive(wanted && [UIApplication sharedApplication].applicationState == UIApplicationStateActive);
    dispatch_async(dispatch_get_main_queue(), ^{
        Refresh(bar, NO);
        NFBUnifiedHomeSignViewChanged();  // the "A+B / B만" tag goes or comes back
    });
}

static BOOL gSyncQueued;

static void SyncAllSoon(void) {
    if (gSyncQueued) return;
    gSyncQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gSyncQueued = NO;
        @try {
            for (UIView* bar in [gBars allObjects]) {
                id segmented = OwnerOf(bar);
                if (segmented) Sync(segmented);
            }
        } @catch (NSException* exception) {
            gBTabNote = [NSString stringWithFormat:@"sync threw %@", exception.name];
        }
    });
}

// UnifiedTimeline.x: the home view changed (long press or a tab).
void NFBUnifiedBTabViewChanged(void) {
    if (![NSThread isMainThread]) return;
    for (UIView* bar in [gBars allObjects]) {
        if (bar.window && BarInstalled(bar)) Refresh(bar, YES);
    }
}

// MARK: - Taps

static void TapB(id segmented, id bar) {
    BOOL wasB = NFBUnifiedHomeViewIsB();
    if (!wasB) NFBUnifiedSetHomeViewB(YES);
    long long selected = [segmented respondsToSelector:@selector(selectedIndex)]
                             ? ((long long (*)(id, SEL))objc_msgSend)(segmented, @selector(selectedIndex))
                             : -1;
    if (selected != 1 && [segmented respondsToSelector:@selector(setSelectedIndex:animated:)]) {
        ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(segmented, @selector(setSelectedIndex:animated:), 1, YES);
    } else if (wasB) {
        // Already there: X's own second tap on Following (to the top).
        SEL tap = @selector(tabBarView:didSelectTabAt:);
        if ([segmented respondsToSelector:tap]) {
            ((void (*)(id, SEL, id, long long))objc_msgSend)(segmented, tap, bar, 1);
        }
    }
    UISelectionFeedbackGenerator* feedback = [UISelectionFeedbackGenerator new];
    [feedback selectionChanged];
    gBTabNote = [NSString stringWithFormat:@"B tab tapped (was %@, page %lld)", wasB ? @"B only" : @"mixed", selected];
    dispatch_async(dispatch_get_main_queue(), ^{
        Refresh(bar, YES);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        Refresh(bar, NO);
    });
}

// MARK: - Hooks

%hook _TtC10TFNUISwift29LegacySegmentedViewController

- (long long)numberOfTabsIn:(id)bar {
    long long count = %orig;
    if (![NSThread isMainThread] || !IsHomeSegmented(self) || ![bar isKindOfClass:[UIView class]]) return count;
    objc_setAssociatedObject(bar, kOwnCountKey, @(count), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!objc_getAssociatedObject(bar, kOwnerKey)) {
        NFBWeakBox* box = [NFBWeakBox new];
        box.object = self;
        objc_setAssociatedObject(bar, kOwnerKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!gBars) gBars = [NSHashTable weakObjectsHashTable];
    [gBars addObject:bar];
    if (!objc_getAssociatedObject(bar, kInstalledKey)) {
        BOOL wanted = BTabWanted() && count >= 2;
        objc_setAssociatedObject(bar, kInstalledKey, @(wanted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (wanted) MarkLive([UIApplication sharedApplication].applicationState == UIApplicationStateActive);
    }
    return BarInstalled(bar) ? count + 1 : count;
}

- (id)tabBarView:(id)bar descriptorAtIndex:(long long)index {
    if (index == BIndex(bar)) {
        id forYou = %orig(bar, 0);
        return BDescriptorFrom(forYou) ?: forYou;
    }
    return %orig;
}

- (id)tabBarView:(id)bar tabGroupAtIndex:(long long)index {
    if (index == BIndex(bar)) return %orig(bar, 0);
    return %orig;
}

- (id)tabBarView:(id)bar menuForTabAtIndex:(long long)index {
    if (index == BIndex(bar)) return nil;
    return %orig;
}

- (BOOL)tabBarView:(id)bar isUnreadIndicatorTabAt:(long long)index {
    if (index == BIndex(bar)) return NO;
    return %orig;
}

- (BOOL)tabBarView:(id)bar shouldSelectTabAt:(long long)index {
    if (index == BIndex(bar)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            TapB(self, bar);
        });
        return NO;
    }
    return %orig;
}

- (void)tabBarView:(id)bar didSelectTabAt:(long long)index {
    if (index == BIndex(bar)) {
        TapB(self, bar);
        return;
    }
    %orig;
}

- (void)tabBarView:(id)bar didLongPressTabAt:(long long)index {
    if (index == BIndex(bar)) return;
    %orig;
}

- (void)tabBarView:(id)bar didSelectInnerTab:(long long)inner atGroupIndex:(long long)index {
    if (index == BIndex(bar)) return;
    %orig;
}

- (void)viewDidLayoutSubviews {
    %orig;
    if (IsHomeSegmented(self)) {
        UIView* bar = BarOf(self);
        if (bar && objc_getAssociatedObject(bar, kInstalledKey) && BTabWanted() != BarInstalled(bar)) SyncAllSoon();
    }
}

%end

%hook _TtC10TFNUISwift25LegacySegmentedTabBarView

- (void)collectionView:(UICollectionView*)list didSelectItemAtIndexPath:(NSIndexPath*)path {
    if (BarInstalled(self) && path.item == BIndex(self)) {
        id segmented = OwnerOf(self);
        if (segmented) {
            TapB(segmented, self);
            return;
        }
    }
    if (BarInstalled(self) && path.item == 1 && NFBUnifiedHomeViewIsB()) {
        // Following: back to A and B mixed.
        NFBUnifiedSetHomeViewB(NO);
        gBTabNote = @"Following tapped: mixed";
    }
    %orig;
}

- (UICollectionViewCell*)collectionView:(UICollectionView*)list cellForItemAtIndexPath:(NSIndexPath*)path {
    UICollectionViewCell* cell = %orig;
    if (BarInstalled(self)) RefreshAllSoon();
    return cell;
}

- (void)layoutSubviews {
    %orig;
    if (BarInstalled(self) && NFBUnifiedHomeViewIsB()) RefreshAllSoon();
}

%end

%hook _TtC10TFNUISwift31LegacySegmentedHighlightBarView

- (void)setFrame:(CGRect)frame {
    UIView* bar = BarAbove(self);
    if (!BarInstalled(bar)) {
        %orig;
        return;
    }
    objc_setAssociatedObject(self, kRawFrameKey, [NSValue valueWithCGRect:frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGRect mapped = frame;
    @try {
        mapped = MappedUnderline(self, frame);
    } @catch (__unused NSException* exception) {
    }
    %orig(mapped);
    if (ShowsB(bar)) RefreshAllSoon();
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
    for (UIView* bar in [gBars allObjects]) {
        [out appendFormat:@"  bar %p: in window %@, installed %@, X tabs %ld\n", bar, bar.window ? @"yes" : @"no",
                          BarInstalled(bar) ? @"yes" : @"no", (long)OwnCount(bar)];
    }
    [out appendFormat:@"  last: %@\n", gBTabNote];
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
                        for (UIView* bar in [gBars allObjects]) {
                            if (bar.window && BarInstalled(bar)) {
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
                            if (gBars.count) SyncAllSoon();
                        });
                    }];
}
