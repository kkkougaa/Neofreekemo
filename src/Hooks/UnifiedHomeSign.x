//
//  UnifiedHomeSign.x
//  NeoFreeBird
//
//  7.3.151: a standing sign that the A/B unified mode is in use
//  (UnifiedTimeline.x has the mode itself).
//
//  After the dock's "통합 계정" circle is chosen, the account avatar at the
//  leading end of the home navigation bar is still A's alone. While the mode is
//  active, B's small picture sits on that avatar's lower trailing corner, as on
//  the dock's unified circle (AccountBubbles.x: 0.47 of the avatar, round, a
//  border). It is taken off as soon as the mode is not active.
//
//  The avatar button, X 12.44 (XAppLibraries dump):
//    _TtC11TwitterDash26TabRootAvatarBarButtonItem   ivar containerView
//    _TtC11TwitterDashP33_…26TabRootAvatarContainerView
//        ivars avatarView / badgeView, -layoutSubviews, -hitTest:withEvent:
//    _TtC11TwitterDash19DashAvatarImageView : TUIAvatarImageView  -setAccount:
//  The shake dump's NAV BAR tree ends at NavigationButtonBar.ItemWrapperView
//  with nothing under it because DebugDump.x skips "TwitterDash" classes.
//
//  Every tab root has such a button, so the sign is put only on the one whose
//  navigation controller's root is the home screen
//  (TwitterHomeFeatureImplementation.HomeTimelineContainerViewController, as
//  the shake dump's window tree shows it). Nothing else is searched for: a
//  view that is not that container class never gets the sign.
//
//  On-device UI only; nothing here talks to X's servers.
//
//  7.3.151, later the same version: the home button shows the pair the
//  notifications tab shows (UnifiedNotifications.x): A's picture, X's own and
//  untouched, and B's picture next to it at the same size (measured from X's
//  avatar view), as a bar button item of ours put right after X's avatar item
//  in the home root's navigationItem.leftBarButtonItems. On home it is a plain
//  pair: both in full colour, no highlight, no switching; a tap on B's picture
//  does what X's avatar does (-didTapAvatar on X's item). It fades in and out
//  with the mode. The small picture on A's corner described above is now only
//  the fallback, for when X's avatar item cannot be found or the bar does not
//  show our item. This file's hook on the avatar buttons' layoutSubviews also
//  tells UnifiedNotifications.x when the notifications tab's button was laid out.
//
//  7.3.152: B's picture is exactly the size of X's A picture (X's avatar is
//  now found however deep it sits and measured as drawn), and one glass
//  capsule goes round the two instead of a glass circle round each: X's own
//  bar platter when it will share one between the two items, else one of ours.
//

#import "HookHelpers.h"
#import "../Core/NFBHaptics.h"

extern BOOL NFBUnifiedIsActive(void);
extern BOOL NFBUnifiedDockPair(id* outA, id* outB);
extern UIColor* NFBUnifiedBColor(void);

extern void NFBUnifiedNotificationsAvatarLaidOut(UIView* container);
extern BOOL NFBUnifiedHomeViewIsB(void);
extern NSInteger NFBUnifiedBLoadState(void);
extern void NFBUnifiedRetryB(void);
extern BOOL NFBUnifiedBDMWebEnabled(void);         // UnifiedBDMWeb.x
extern BOOL NFBUnifiedOpenBDMWeb(NSString* recipientID);
static void HSPlaceModeTag(void);
static void HSRemoveModeTag(void);
static void HSUpdateBDot(void);

// 7.3.164: the home Following tab's "B only" view (UnifiedTimeline.x). Mixed:
// one capsule round both pictures, both in full colour. B only: the glass is
// a circle behind B's picture alone and X's A picture is dimmed, as on the
// notifications switch (0.6).
static const CGFloat kHSUnselectedAlpha = 0.6;
static BOOL gPairShowsB = NO;     // what the capsule was last drawn for
static BOOL gPairAnimateNext = NO;

NSString* NFBUnifiedHomeSignDebugText(void);

static const NSInteger kHomeSignTag = 0x4E4648;  // "NFH"
static const void* kHomeSignIsHomeKey = &kHomeSignIsHomeKey;
static const void* kHomeSignSeenKey = &kHomeSignSeenKey;

// All of this is main thread only.
static BOOL gSignWanted = NO;          // the mode is active and B is known
static NSString* gSignBID;             // B's user ID the picture belongs to
static NSString* gSignLabel;           // VoiceOver
static UIImage* gSignImage;
static BOOL gSignImageReal = NO;       // NO: the letter placeholder
static CFAbsoluteTime gSignImageTriedAt = 0;
static CFAbsoluteTime gSignEvaluatedAt = 0;
static BOOL gSignEvaluatePending = NO;
static BOOL gSignLatePending = NO;
static BOOL gSignHookContainer = NO;
static BOOL gSignHookAccount = NO;
static NSHashTable<UIView*>* gSignContainers;  // weak
static NSString* gSignContainerClass;
static NSString* gSignAvatarClass;
static NSString* gSignRootClass;       // root of the last container's navigation controller
static NSMutableArray<NSString*>* gSignLog;

// The home pair (B's picture as a second bar item).
static UIBarButtonItem* gPairItem;               // ours
static __weak UIViewController* gPairHolder;     // whose navigationItem holds it
static __weak UIBarButtonItem* gPairAvatarItem;  // X's avatar item it follows
static __weak UIView* gPairContainer;            // X's avatar button view
static CFAbsoluteTime gPairPlacedAt = 0;
static BOOL gPairFailed = NO;
static BOOL gPairNotFoundLogged = NO;
static NSString* gPairPlacement = @"none";
static CGFloat gPairPictureSize = 0;
static CGFloat gPairNaturalSize = 0;  // X's avatar as X draws it, before our scale
// 7.3.152: one glass capsule behind both pictures (see "The capsule" below).
static const CGFloat kPairPad = 4.0;             // glass past the pictures, every side
static UIVisualEffectView* gPairCapsule;
static NSLayoutConstraint* gPairWidth;
static NSLayoutConstraint* gPairHeight;
static BOOL gPairPlaceQueued = NO;
static NSString* gPairCapsuleNote = @"-";
static NSString* gPairBackgroundNote = @"-";
static const void* kHSHidBackgroundKey = &kHSHidBackgroundKey;    // on a bar item: its own hidesSharedBackground
static const void* kHSSharedBackgroundKey = &kHSSharedBackgroundKey;  // on a bar item: its own sharesBackground
// How the two pictures get one glass: 0 = asked X's bar to put both items on
// one platter, not seen yet; 1 = X's bar did; 2 = it did not, a capsule of ours.
static NSInteger gPairGlassMode = 0;

static void HSLog(NSString* line) {
    static NSDateFormatter* formatter;
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.dateFormat = @"HH:mm:ss";
    }
    if (!gSignLog) gSignLog = [NSMutableArray array];
    [gSignLog addObject:[NSString stringWithFormat:@"%@ %@", [formatter stringFromDate:[NSDate date]], line]];
    while (gSignLog.count > 12) [gSignLog removeObjectAtIndex:0];
}

// MARK: - Helpers (local copies; each Unified file keeps its own)

static id HSGetter(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return nil;
    NSMethodSignature* signature = [object methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 2 || signature.methodReturnType[0] != '@') return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException* exception) {
        return nil;
    }
}

static long long HSNumber(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return 0;
    NSMethodSignature* signature = [object methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 2) return 0;
    char type = signature.methodReturnType[0];
    @try {
        if (type == 'q' || type == 'Q' || type == 'l' || type == 'L') {
            return ((long long (*)(id, SEL))objc_msgSend)(object, selector);
        }
    } @catch (__unused NSException* exception) {
    }
    return 0;
}

static NSString* HSUserID(id account) {
    if (!account) return nil;
    id user = HSGetter(account, @"user");
    for (id source in @[ account, user ?: [NSNull null] ]) {
        if (source == [NSNull null]) continue;
        for (NSString* name in @[ @"userID", @"userId", @"userIDString" ]) {
            long long number = HSNumber(source, name);
            if (number > 0) return [NSString stringWithFormat:@"%lld", number];
            id value = HSGetter(source, name);
            if ([value isKindOfClass:[NSString class]] && [value length] > 0) return value;
            if ([value isKindOfClass:[NSNumber class]] && [value longLongValue] > 0) {
                return [NSString stringWithFormat:@"%lld", [value longLongValue]];
            }
        }
    }
    return nil;
}

static NSString* HSUsername(id account) {
    if (!account) return nil;
    id user = HSGetter(account, @"user");
    for (id source in @[ account, user ?: [NSNull null] ]) {
        if (source == [NSNull null]) continue;
        for (NSString* name in @[ @"username", @"screenName", @"displayUsername" ]) {
            id value = HSGetter(source, name);
            if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
                return [value hasPrefix:@"@"] ? value : [@"@" stringByAppendingString:value];
            }
        }
    }
    return nil;
}

// B's picture: the file AccountBubbles.x keeps by user ID, else that account's
// avatar if one is on screen, else nil.
static UIImage* HSStoredPicture(NSString* userID, BOOL lookOnScreen) {
    if (userID.length == 0) return nil;
    NSURL* base = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                         inDomains:NSUserDomainMask].firstObject;
    NSString* path = [[base URLByAppendingPathComponent:@"NFBAccountAvatars"]
                         URLByAppendingPathComponent:[userID stringByAppendingString:@".img"]].path;
    NSData* data = path.length ? [NSData dataWithContentsOfFile:path] : nil;
    UIImage* stored = data.length ? [UIImage imageWithData:data] : nil;
    if (stored || !lookOnScreen) return stored;
    __block UIImage* found = nil;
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
    return found;
}

// A "B" in a circle until the picture is found.
static UIImage* HSLetterPicture(UIColor* color) {
    UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(28, 28)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext* context) {
        [(color ?: [UIColor systemOrangeColor]) setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 28, 28)] fill];
        NSDictionary* attributes = @{
            NSFontAttributeName : [UIFont systemFontOfSize:15 weight:UIFontWeightHeavy],
            NSForegroundColorAttributeName : UIColor.whiteColor
        };
        NSString* letter = @"B";
        CGSize size = [letter sizeWithAttributes:attributes];
        [letter drawAtPoint:CGPointMake((28 - size.width) / 2, (28 - size.height) / 2) withAttributes:attributes];
    }];
}

// MARK: - The sign on one avatar button

// Whether this button's navigation controller starts at the home screen.
// `found` says whether a navigation controller was reached at all.
static BOOL HSContainerIsHome(UIView* container, BOOL* found) {
    *found = NO;
    UIResponder* responder = container;
    NSInteger budget = 40;
    while (responder && budget-- > 0) {
        if ([responder isKindOfClass:[UINavigationController class]]) {
            UIViewController* root = ((UINavigationController*)responder).viewControllers.firstObject;
            if (!root) return NO;
            *found = YES;
            NSString* name = NSStringFromClass([root class]);
            gSignRootClass = name;
            return [name containsString:@"HomeTimelineContainerViewController"];
        }
        responder = responder.nextResponder;
    }
    return NO;
}

// MARK: - The home pair

@interface NFBHomePairTarget : NSObject
+ (instancetype)shared;
- (void)tapped:(UIButton*)button;
- (void)longPressed:(UILongPressGestureRecognizer*)recognizer;
@end

@implementation NFBHomePairTarget

+ (instancetype)shared {
    static NFBHomePairTarget* target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        target = [NFBHomePairTarget new];
    });
    return target;
}

// B's picture on home is part of X's avatar button as far as taps go.
- (void)tapped:(__unused UIButton*)button {
    // 7.3.185: with B's sign showing that B did not answer, a tap asks B again.
    if (NFBUnifiedBLoadState() == 2) {
        NFBHapticTap();
        NFBUnifiedRetryB();
        return;
    }
    UIBarButtonItem* avatarItem = gPairAvatarItem;
    SEL tap = NSSelectorFromString(@"didTapAvatar");
    if (!avatarItem || ![avatarItem respondsToSelector:tap]) return;
    @try {
        ((void (*)(id, SEL))objc_msgSend)(avatarItem, tap);
    } @catch (__unused NSException* exception) {
    }
}

// 7.3.218: a long press on B's picture opens B's DMs on the web
// (UnifiedBDMWeb.x), in a screen kept apart from A's.
- (void)longPressed:(UILongPressGestureRecognizer*)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) return;
    if (!NFBUnifiedBDMWebEnabled()) return;
    HSLog(@"pair: long press, B DM web");
    NFBUnifiedOpenBDMWeb(nil);
}

@end

static void HSRestoreSharedBackground(UIBarButtonItem* item);
static UIView* HSAvatarViewIn(UIView* view, NSInteger depth);

// B's picture fades out, then its bar item goes.
static void HSPairRemove(NSString* why) {
    HSRemoveModeTag();  // 7.3.185
    UIBarButtonItem* ours = gPairItem;
    if (!ours) return;
    UIViewController* holder = gPairHolder;
    UIBarButtonItem* avatarItem = gPairAvatarItem;
    UIVisualEffectView* capsule = gPairCapsule;
    // X's avatar is its own size again.
    UIView* scaled = gPairContainer;
    UIView* aPicture = HSAvatarViewIn(scaled, 0);
    if (aPicture && aPicture.alpha != 1.0) aPicture.alpha = 1.0;  // 7.3.164: A is never left dimmed
    gPairShowsB = NO;
    if (scaled && !CATransform3DIsIdentity(scaled.layer.sublayerTransform)) scaled.layer.sublayerTransform = CATransform3DIdentity;
    gPairNaturalSize = 0;
    gPairItem = nil;
    gPairHolder = nil;
    gPairAvatarItem = nil;
    gPairContainer = nil;
    gPairCapsule = nil;
    gPairWidth = nil;
    gPairHeight = nil;
    gPairPlacement = @"none";
    gPairCapsuleNote = @"-";
    gPairGlassMode = 0;
    HSLog([NSString stringWithFormat:@"pair taken off (%@)", why]);
    void (^drop)(void) = ^{
        // The capsule goes and the bar's own glass round X's avatar comes back,
        // unless a pair is on that very item again by now (this runs after
        // the fade, and it undid the new pair's sharing: two platters).
        [capsule removeFromSuperview];
        if (avatarItem != gPairAvatarItem) HSRestoreSharedBackground(avatarItem);
        NSMutableArray<UIBarButtonItem*>* items = [holder.navigationItem.leftBarButtonItems mutableCopy];
        if ([items containsObject:ours]) {
            [items removeObject:ours];
            holder.navigationItem.leftBarButtonItems = items;
        }
    };
    UIView* side = ours.customView;
    if (!side.window) {
        drop();
        return;
    }
    side.userInteractionEnabled = NO;
    BOOL calm = UIAccessibilityIsReduceMotionEnabled();
    CGRect folded = capsule.frame;
    folded.size.width = CGRectGetHeight(folded);  // back round A's picture, on the left
    [UIView animateWithDuration:0.25
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
                         side.alpha = 0.0;
                         capsule.alpha = 0.0;
                         if (!calm) {
                             // 7.3.195: B slips back under A and the capsule closes up.
                             side.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(-10, 0), 0.7, 0.7);
                             if (capsule.superview && CGRectGetWidth(folded) > 0) capsule.frame = folded;
                         }
                     }
                     completion:^(__unused BOOL finished) {
                         drop();
                     }];
}

// X's avatar bar item whose view is this button, and the controller whose
// navigation item holds it. nil when it cannot be told.
static UIBarButtonItem* HSAvatarItemFor(UIView* container, UIViewController** outHolder) {
    Class itemClass = objc_getClass("_TtC11TwitterDash26TabRootAvatarBarButtonItem");
    if (!itemClass) return nil;
    UINavigationController* navigation = nil;
    UIResponder* responder = container;
    NSInteger budget = 40;
    while (responder && budget-- > 0) {
        if ([responder isKindOfClass:[UINavigationController class]]) {
            navigation = (UINavigationController*)responder;
            break;
        }
        responder = responder.nextResponder;
    }
    UIViewController* root = navigation.viewControllers.firstObject;
    if (!root) return nil;
    NSMutableArray<UIViewController*>* holders = [NSMutableArray arrayWithObject:root];
    [holders addObjectsFromArray:root.childViewControllers];
    for (UIViewController* holder in holders) {
        for (UIBarButtonItem* item in holder.navigationItem.leftBarButtonItems) {
            if ([item isKindOfClass:itemClass] && item.customView == container) {
                if (outHolder) *outHolder = holder;
                return item;
            }
        }
    }
    return nil;
}

// X's avatar picture inside its button, however deep it sits.
static UIView* HSAvatarViewIn(UIView* view, NSInteger depth) {
    Class avatarClass = objc_getClass("TUIAvatarImageView");
    if (!avatarClass || depth > 4) return nil;
    for (UIView* sub in view.subviews) {
        if ([sub isKindOfClass:avatarClass]) return sub;
        UIView* found = HSAvatarViewIn(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

// Where X's avatar picture is drawn, in its button's coordinates (a scale on
// it counts); CGRectNull when it cannot be read.
static CGRect HSAvatarRectIn(UIView* container) {
    UIView* avatar = HSAvatarViewIn(container, 0);
    if (!avatar || avatar.hidden) return CGRectNull;
    CGRect rect = [avatar convertRect:avatar.bounds toView:container];
    CGFloat size = MIN(CGRectGetWidth(rect), CGRectGetHeight(rect));
    if (size < 16 || size > 64) return CGRectNull;
    return rect;
}

// The size of X's own avatar picture in its button; 28 when it cannot be read.
// (7.3.151 only looked at direct subviews of 16...36pt and fell back to 28, so
// B's picture came out smaller than A's.)
static CGFloat HSAvatarSizeIn(UIView* container) {
    CGRect rect = HSAvatarRectIn(container);
    if (CGRectIsNull(rect)) return 28;
    return round(MIN(CGRectGetWidth(rect), CGRectGetHeight(rect)) * 2) / 2;
}

// MARK: - The capsule (7.3.152)
//
// Both pictures are the same size and one glass capsule goes round the two.
//
// X 12.44 draws its navigation bar itself (XServiceLibraries dump: XNavigation's
// LiquidNavigationBarView; every group of bar items is a
// LiquidNavigationBarItemGroupView with ivars `glass` and `slots`, the platter
// seen round each item). Its binary reads UIBarButtonItem's `sharesBackground`
// and `hidesSharedBackground` (both selectors are in XServiceLibraries, with a
// Swift `sharesPlatterWithNeighbours`), and in 7.3.151 our item and X's avatar
// item came out as two groups, a circle each.
//
// 1. Both items are told to share (`sharesBackground` YES; X's item gets its
//    own value back when the pair goes) before ours is put in the bar. When
//    the two then sit in the same ItemGroupView, X's own platter is the
//    capsule and nothing else is done.
// 2. When after 0.8s they are still in different groups (or the bar is not
//    that one), both platters are switched off (`hidesSharedBackground`) and
//    a capsule of ours is put at the back of the nearest view that holds both
//    items, sized from the two pictures.

// Liquid Glass when the app has it on (iOS 26), a thin blur otherwise.
static UIVisualEffect* HSGlassEffect(void) {
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (NFBLiquidGlassEnabled() && glassClass) {
        id effect = [[glassClass alloc] init];
        if ([effect isKindOfClass:[UIVisualEffect class]]) return effect;
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
}

// Sets a BOOL property of a bar item, remembering under `key` what it was.
// NO when this iOS has no such property.
static BOOL HSSetItemFlag(UIBarButtonItem* item, NSString* getter, NSString* setter, const void* key, BOOL value) {
    SEL get = NSSelectorFromString(getter);
    SEL set = NSSelectorFromString(setter);
    if (!item || ![item respondsToSelector:get] || ![item respondsToSelector:set]) return NO;
    BOOL now = ((BOOL (*)(id, SEL))objc_msgSend)(item, get);
    if (!objc_getAssociatedObject(item, key)) {
        objc_setAssociatedObject(item, key, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (now != value) ((void (*)(id, SEL, BOOL))objc_msgSend)(item, set, value);
    return YES;
}

static void HSRestoreItemFlag(UIBarButtonItem* item, NSString* setter, const void* key) {
    NSNumber* was = item ? objc_getAssociatedObject(item, key) : nil;
    if (!was) return;
    SEL set = NSSelectorFromString(setter);
    if ([item respondsToSelector:set]) ((void (*)(id, SEL, BOOL))objc_msgSend)(item, set, was.boolValue);
    objc_setAssociatedObject(item, key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

__attribute__((unused)) static BOOL HSShareBackground(UIBarButtonItem* item) {
    return HSSetItemFlag(item, @"sharesBackground", @"setSharesBackground:", kHSSharedBackgroundKey, YES);
}

static BOOL HSHideSharedBackground(UIBarButtonItem* item) {
    return HSSetItemFlag(item, @"hidesSharedBackground", @"setHidesSharedBackground:", kHSHidBackgroundKey, YES);
}

// X's item as X had it.
static void HSRestoreSharedBackground(UIBarButtonItem* item) {
    HSRestoreItemFlag(item, @"setHidesSharedBackground:", kHSHidBackgroundKey);
    HSRestoreItemFlag(item, @"setSharesBackground:", kHSSharedBackgroundKey);
}

// X's bar's group view (one glass platter) this view sits in; nil in any other bar.
__attribute__((unused)) static UIView* HSGroupViewOf(UIView* view) {
    for (UIView* up = view.superview; up && ![up isKindOfClass:[UIWindow class]]; up = up.superview) {
        // LiquidNavigationBarItemGroupView up to X 12.44, NavigationBarItemGroupView from 12.48.
        if ([NSStringFromClass([up class]) containsString:@"NavigationBarItemGroupView"]) return up;
    }
    return nil;
}

static void HSPlaceCapsuleSoon(void);

// Mode 0 -> 1 or 2 (see above). YES when a capsule of ours is to be drawn.
// 7.3.158 (device, 7.3.157: "keep the pictures' size, make the capsule
// bigger"). The bar's own platter cannot be made bigger: with a shared
// background it holds every item to 36pt (44pt platter), as the 7.3.155 dump
// shows (our 52x52 item came out 52x36). So the pictures are X's own 44pt
// again, the bar's platter round our item is switched off, and the capsule is
// ours: 4pt bigger than the pictures all round (52pt high), put at the very
// back of X's avatar button, where it is behind X's avatar and, X's item
// coming first in the bar, behind our picture too. (7.3.152's capsule went
// into a view above both pictures.) The glass circle of the notifications
// switch sits in the same place and showed right on the device.
static BOOL HSPairWantsOwnCapsule(__unused UIView* container, __unused UIView* side) {
    gPairGlassMode = 2;
    return YES;
}

// The capsule's frame from where the two pictures are now. Nothing of X's is
// moved; the capsule is only ever inserted once per parent (never reordered
// afterwards, so no layout is fought over).
static void HSPlaceCapsule(void) {
    UIBarButtonItem* ours = gPairItem;
    UIView* container = gPairContainer;
    UIView* side = ours.customView;
    UIView* picture = [side viewWithTag:2];
    if (!ours || !picture || !container.window || container.window != side.window) return;
    if (!HSPairWantsOwnCapsule(container, side)) {
        UIVisualEffectView* stale = gPairCapsule;
        if (stale) {
            gPairCapsule = nil;
            [stale removeFromSuperview];
        }
        return;
    }
    UIView* ancestor = container;
    CGRect aRect = HSAvatarRectIn(container);
    if (CGRectIsNull(aRect)) {
        CGFloat size = gPairPictureSize > 0 ? gPairPictureSize : 28;
        aRect = CGRectMake(CGRectGetMidX(container.bounds) - size / 2, CGRectGetMidY(container.bounds) - size / 2, size, size);
    }
    CGRect a = [container convertRect:aRect toView:ancestor];
    CGRect b = [side convertRect:picture.frame toView:ancestor];
    BOOL showsB = NFBUnifiedHomeViewIsB();
    CGRect frame = CGRectInset(showsB ? b : CGRectUnion(a, b), -kPairPad, -kPairPad);
    if (CGRectGetHeight(frame) > 80 || CGRectGetWidth(frame) > 220 || CGRectGetWidth(frame) < CGRectGetHeight(frame)) {
        // Not side by side in one bar (mid transition, or a layout this was not written for).
        gPairCapsuleNote = [NSString stringWithFormat:@"odd frame %@, left as it was", NSStringFromCGRect(frame)];
        return;
    }
    UIVisualEffectView* capsule = gPairCapsule;
    BOOL fresh = NO;
    if (!capsule) {
        capsule = [[UIVisualEffectView alloc] initWithEffect:HSGlassEffect()];
        capsule.userInteractionEnabled = NO;
        capsule.clipsToBounds = YES;
        capsule.isAccessibilityElement = NO;
        if ([capsule.effect isKindOfClass:[UIBlurEffect class]]) capsule.contentView.backgroundColor = [UIColor tertiarySystemFillColor];
        gPairCapsule = capsule;
        capsule.alpha = 0.0;
        fresh = YES;
    }
    if (capsule.superview != ancestor) {
        [ancestor insertSubview:capsule atIndex:0];
        HSLog([NSString stringWithFormat:@"capsule put in %@", NSStringFromClass([ancestor class])]);
    }
    BOOL animate = gPairAnimateNext && showsB != gPairShowsB;
    gPairAnimateNext = NO;
    gPairShowsB = showsB;
    UIView* aPicture = HSAvatarViewIn(container, 0);
    CGFloat aAlpha = showsB ? kHSUnselectedAlpha : 1.0;
    CGFloat radius = CGRectGetHeight(frame) / 2;
    void (^apply)(void) = ^{
        if (!CGRectEqualToRect(capsule.frame, frame)) capsule.frame = frame;
        if (capsule.layer.cornerRadius != radius) capsule.layer.cornerRadius = radius;
        if (aPicture && aPicture.alpha != aAlpha) aPicture.alpha = aAlpha;
        if (picture.alpha != 1.0) picture.alpha = 1.0;
    };
    if (fresh) {
        // 7.3.195: the mode came on: the capsule opens out from round A's
        // picture to hold both (reduce motion: it only fades in).
        if (!UIAccessibilityIsReduceMotionEnabled()) {
            CGRect start = CGRectInset(a, -kPairPad, -kPairPad);
            start.origin.y = CGRectGetMinY(frame);
            start.size.height = CGRectGetHeight(frame);
            start.size.width = MAX(CGRectGetHeight(frame), MIN(CGRectGetWidth(start), CGRectGetWidth(frame)));
            capsule.frame = start;
            capsule.layer.cornerRadius = radius;
        }
        [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
                             capsule.alpha = 1.0;
                             apply();
                         } completion:nil];
    } else if (animate) {
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:apply completion:nil];
    } else {
        apply();
    }
    gPairCapsuleNote = [NSString stringWithFormat:@"%@ in %@ (%@)", NSStringFromCGRect(frame), NSStringFromClass([ancestor class]),
                                                  showsB ? @"B only: B lit, A dimmed" : @"mixed: both"];
    HSPlaceModeTag();
    HSUpdateBDot();
}

// MARK: - 7.3.185: what the Following tab shows, written on the tab
//
// The user: the long press on the home tab that goes between "mixed" and
// "B only" left nothing to read on screen but the capsule. A small tag left
// of the Following tab's title says it: "A+B" (mixed, plain) or "B만" (B only,
// in B's colour). It sits on X's own dropdown button over that tab
// (…MenuOverlayButton, which only the Following tab has), never takes a tap,
// and goes when the mode is not active.

static const NSInteger kModeTagTag = 0x4E464D54;  // "NFMT"
static __weak UIView* gModeTagButton;
static NSString* gModeTagNote = @"-";

static UIView* HSFindClassSuffix(UIView* view, NSString* suffix, NSInteger depth) {
    if (depth > 40 || !view) return nil;
    if ([NSStringFromClass([view class]) hasSuffix:suffix] && view.window && !view.hidden) return view;
    for (UIView* sub in view.subviews) {
        UIView* found = HSFindClassSuffix(sub, suffix, depth + 1);
        if (found) return found;
    }
    return nil;
}

// The tab's own title: a label of a …SegmentedTabCell under the button.
static UILabel* HSTabTitleUnder(UIView* button) {
    UIWindow* window = button.window;
    CGRect area = [button convertRect:button.bounds toView:window];
    __block UILabel* found = nil;
    EnumerateSubviewsRecursively(window, ^(UIView* view) {
        if (found || ![view isKindOfClass:[UILabel class]] || view.hidden || !((UILabel*)view).text.length) return;
        BOOL inCell = NO;
        for (UIView* up = view.superview; up && !inCell; up = up.superview) {
            if ([NSStringFromClass([up class]) containsString:@"SegmentedTabCell"]) inCell = YES;
        }
        if (!inCell) return;
        CGRect frame = [view convertRect:view.bounds toView:window];
        if (CGRectContainsPoint(area, CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)))) found = (UILabel*)view;
    });
    return found;
}

static void HSRemoveModeTag(void) {
    [[gModeTagButton viewWithTag:kModeTagTag] removeFromSuperview];
}

extern BOOL NFBUnifiedBTabShown(void);  // UnifiedHomeBTab.x

static void HSPlaceModeTag(void) {
    UIView* container = gPairContainer;
    UIWindow* window = container.window;
    UIView* button = gModeTagButton;
    BOOL active = NFBUnifiedIsActive() && gPairItem && window;
    // 7.3.217: the B tab right of Following already says which view is on.
    if (active && NFBUnifiedBTabShown()) {
        [[button viewWithTag:kModeTagTag] removeFromSuperview];
        gModeTagNote = @"B tab shown: no tag";
        return;
    }
    if (!active) {
        [[button viewWithTag:kModeTagTag] removeFromSuperview];
        gModeTagNote = @"not active";
        return;
    }
    if (!button || button.window != window) {
        button = HSFindClassSuffix(window, @"MenuOverlayButton", 0);
        gModeTagButton = button;
    }
    if (!button) {
        gModeTagNote = @"Following tab's dropdown button not found";
        return;
    }
    UILabel* title = HSTabTitleUnder(button);
    if (!title) {
        gModeTagNote = @"Following tab's title not found";
        return;
    }
    UILabel* tag = (UILabel*)[button viewWithTag:kModeTagTag];
    if (!tag) {
        tag = [UILabel new];
        tag.tag = kModeTagTag;
        tag.userInteractionEnabled = NO;
        tag.textAlignment = NSTextAlignmentCenter;
        tag.clipsToBounds = YES;
        tag.font = [UIFont systemFontOfSize:10 weight:UIFontWeightBold];
        [button addSubview:tag];
    }
    BOOL showsB = NFBUnifiedHomeViewIsB();
    BOOL korean = [[NSLocale preferredLanguages].firstObject hasPrefix:@"ko"];
    UIColor* bColor = NFBUnifiedBColor() ?: [UIColor systemOrangeColor];
    tag.text = showsB ? (korean ? @"B만" : @"B only") : @"A+B";
    tag.textColor = showsB ? UIColor.whiteColor : [UIColor secondaryLabelColor];
    tag.backgroundColor = showsB ? bColor : [UIColor tertiarySystemFillColor];
    tag.accessibilityLabel = showsB ? (korean ? @"B 계정만 보는 중" : @"Showing B only") : (korean ? @"A와 B를 섞어 보는 중" : @"Showing A and B");
    CGSize size = [tag.text sizeWithAttributes:@{NSFontAttributeName : tag.font}];
    CGFloat width = ceil(size.width) + 10, height = 15;
    CGRect titleFrame = [title convertRect:title.bounds toView:button];
    CGRect frame = CGRectMake(CGRectGetMinX(titleFrame) - 6 - width, round(CGRectGetMidY(titleFrame) - height / 2), width, height);
    if (frame.origin.x < 2) frame.origin.x = 2;
    tag.layer.cornerRadius = height / 2;
    if (!CGRectEqualToRect(tag.frame, frame)) tag.frame = frame;
    [button bringSubviewToFront:tag];
    gModeTagNote = [NSString stringWithFormat:@"%@ at %@ left of \"%@\"", tag.text, NSStringFromCGRect(frame), title.text];
}

// MARK: - 7.3.185: B's state on B's picture
//
// B's Following is asked for whenever A refreshes. A small dot on B's
// picture: grey and breathing while B has taken over 1.5 s to answer, red
// with "!" once 15 s have gone by with no answer (a tap on B's picture then
// asks B again). Nothing while B is fine.

static const NSInteger kBDotTag = 3;
static NSString* gBDotNote = @"-";

static void HSUpdateBDot(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            HSUpdateBDot();
        });
        return;
    }
    UIView* side = gPairItem.customView;
    UIView* picture = [side viewWithTag:2];
    if (!side || !picture) return;
    NSInteger state = NFBUnifiedBLoadState();
    UILabel* dot = (UILabel*)[side viewWithTag:kBDotTag];
    static CFAbsoluteTime loadingSince = 0;
    if (state == 1 && loadingSince == 0) loadingSince = CFAbsoluteTimeGetCurrent();
    if (state != 1) loadingSince = 0;
    BOOL showLoading = state == 1 && CFAbsoluteTimeGetCurrent() - loadingSince >= 1.5;
    if (state == 1) {
        // Look again when it may have changed (1.5 s, 15 s).
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(showLoading ? 14 * NSEC_PER_SEC : 1.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           HSUpdateBDot();
                       });
    }
    if (state == 0 || (state == 1 && !showLoading)) {
        if (dot && !dot.hidden) {
            [dot.layer removeAllAnimations];
            dot.hidden = YES;
        }
        gBDotNote = state == 0 ? @"B fine" : @"B asked, waiting under 1.5 s";
        return;
    }
    if (!dot) {
        dot = [UILabel new];
        dot.tag = kBDotTag;
        dot.userInteractionEnabled = NO;
        dot.textAlignment = NSTextAlignmentCenter;
        dot.clipsToBounds = YES;
        dot.layer.borderColor = UIColor.systemBackgroundColor.CGColor;
        dot.layer.borderWidth = 1.5;
        [side addSubview:dot];
    }
    BOOL failed = state == 2;
    CGFloat d = failed ? 13 : 10;
    CGRect p = picture.frame;
    dot.frame = CGRectMake(CGRectGetMaxX(p) - d + 2, CGRectGetMaxY(p) - d + 2, d, d);
    dot.layer.cornerRadius = d / 2;
    dot.backgroundColor = failed ? [UIColor systemRedColor] : [UIColor systemGrayColor];
    dot.text = failed ? @"!" : nil;
    dot.font = [UIFont systemFontOfSize:9 weight:UIFontWeightHeavy];
    dot.textColor = UIColor.whiteColor;
    dot.hidden = NO;
    [side bringSubviewToFront:dot];
    [dot.layer removeAllAnimations];
    if (!failed) {
        CABasicAnimation* breathe = [CABasicAnimation animationWithKeyPath:@"opacity"];
        breathe.fromValue = @1.0;
        breathe.toValue = @0.35;
        breathe.duration = 0.8;
        breathe.autoreverses = YES;
        breathe.repeatCount = HUGE_VALF;
        [dot.layer addAnimation:breathe forKey:@"breathe"];
    }
    side.accessibilityHint = failed ? @"B did not answer. Tap to ask again." : nil;
    gBDotNote = failed ? @"B did not answer: red dot, a tap asks again" : @"B loading: grey dot";
}

// UnifiedTimeline.x: B was asked or answered.
void NFBUnifiedBLoadStateChanged(void) {
    HSUpdateBDot();
}

// After the bar has put the items where they go.
static void HSPlaceCapsuleSoon(void);

// 7.3.164: the home view changed (UnifiedTimeline.x's long press).
void NFBUnifiedHomeSignViewChanged(void) {
    if (![NSThread isMainThread]) return;
    gPairAnimateNext = YES;
    HSPlaceCapsuleSoon();
}

static void HSPlaceCapsuleSoon(void) {
    if (gPairPlaceQueued || !gPairItem) return;
    gPairPlaceQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gPairPlaceQueued = NO;
        @try {
            HSPlaceCapsule();
        } @catch (__unused NSException* exception) {
        }
    });
}

// B's side of the pair: tells the capsule when the bar lays it out.
@interface NFBHomePairSide : UIButton
@end

@implementation NFBHomePairSide

- (void)layoutSubviews {
    [super layoutSubviews];
    HSPlaceCapsuleSoon();
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    HSPlaceCapsuleSoon();
}

@end

// YES when B's picture stands next to this (home) button as a bar item, so
// the corner sign is not needed. Bar items are only changed on `recheck`
// (state changes, never from inside the button's layout).
static BOOL HSPairEnsure(UIView* container, BOOL recheck) {
    if (gPairFailed) return NO;
    UIBarButtonItem* ours = gPairItem;
    if (!recheck) return ours != nil && gPairContainer == container;
    // 7.3.157 (device dump of 7.3.155): after an account switch two home
    // avatar buttons were alive, the old one off screen, and every look took
    // the pair from one and gave it to the other ("the avatar item changed",
    // over and over). Only a button on screen gets or loses the pair.
    if (!container.window) return ours != nil && gPairContainer == container;
    UIViewController* holder = nil;
    UIBarButtonItem* avatarItem = HSAvatarItemFor(container, &holder);
    if (!avatarItem || !holder) {
        if (ours && gPairContainer == container) HSPairRemove(@"X's avatar item not found");
        if (!gPairNotFoundLogged) {
            gPairNotFoundLogged = YES;
            HSLog(@"pair: X's avatar item not found in leftBarButtonItems, corner sign instead");
        }
        return NO;
    }
    if (ours && (gPairHolder != holder || gPairAvatarItem != avatarItem)) {
        HSPairRemove(@"the avatar item changed");
        ours = nil;
    }
    if (ours && container.window && !ours.customView.window && [holder.navigationItem.leftBarButtonItems containsObject:ours] &&
        CFAbsoluteTimeGetCurrent() - gPairPlacedAt > 1.5) {
        // The bar does not show our item: the corner sign from now on.
        gPairFailed = YES;
        HSPairRemove(@"the bar did not show it");
        HSLog(@"pair: fallback to the corner sign");
        return NO;
    }
    BOOL created = NO;
    if (!ours) {
        UIButton* side = [NFBHomePairSide buttonWithType:UIButtonTypeCustom];
        side.frame = CGRectMake(0, 0, 36, 36);
        gPairWidth = [side.widthAnchor constraintEqualToConstant:36];
        gPairHeight = [side.heightAnchor constraintEqualToConstant:36];
        gPairWidth.active = YES;
        gPairHeight.active = YES;
        UIImageView* picture = [[UIImageView alloc] initWithFrame:CGRectMake(4, 4, 28, 28)];
        picture.tag = 2;
        picture.contentMode = UIViewContentModeScaleAspectFill;
        picture.clipsToBounds = YES;
        picture.layer.borderWidth = 1.5;
        picture.backgroundColor = [UIColor systemGray4Color];
        picture.userInteractionEnabled = NO;
        [side addSubview:picture];
        [side addTarget:[NFBHomePairTarget shared] action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer* hold = [[UILongPressGestureRecognizer alloc] initWithTarget:[NFBHomePairTarget shared]
                                                                                           action:@selector(longPressed:)];
        hold.minimumPressDuration = 0.45;
        [side addGestureRecognizer:hold];
        ours = [[UIBarButtonItem alloc] initWithCustomView:side];
        gPairItem = ours;
        gPairPlacedAt = CFAbsoluteTimeGetCurrent();
        created = YES;
        // Before it goes into the bar: one platter for the two (see "The capsule").
        gPairGlassMode = 0;
        BOOL hidOurs = HSHideSharedBackground(ours);
        gPairBackgroundNote = [NSString stringWithFormat:@"bar platter round our item: %@; X's item untouched", hidOurs ? @"hidden" : @"no such property"];
    }
    UINavigationItem* item = holder.navigationItem;
    if (![item.leftBarButtonItems containsObject:ours]) {
        NSMutableArray<UIBarButtonItem*>* items = [item.leftBarButtonItems mutableCopy] ?: [NSMutableArray array];
        NSUInteger at = [items indexOfObjectIdenticalTo:avatarItem];
        [items insertObject:ours atIndex:at == NSNotFound ? items.count : at + 1];
        item.leftBarButtonItems = items;
        gPairPlacedAt = CFAbsoluteTimeGetCurrent();
    }
    gPairHolder = holder;
    gPairAvatarItem = avatarItem;
    gPairContainer = container;
    gPairPlacement = @"second bar item";
    UIView* side = ours.customView;
    UIImageView* picture = (UIImageView*)[side viewWithTag:2];
    // The same size as X's A picture; always whole and in full colour here.
    // X's avatar is 44pt in a 36pt button (device dump); ours is the same size.
    CGFloat natural = HSAvatarSizeIn(container);
    gPairNaturalSize = natural;
    CGFloat size = natural;
    gPairPictureSize = size;
    // Our item is as big as X's avatar button (so the two take the same room
    // in the bar), never less than the picture plus the capsule's margin; the
    // picture stays in its middle whatever size the bar gives it.
    CGFloat box = size + 2 * kPairPad;
    // 7.3.160: as wide as the notifications switch's B item (picture + 4pt each
    // side), so B's picture stands at the same place on both tabs; it was 4pt
    // further left here (device screenshots of 7.3.158).
    CGFloat boxWidth = box;
    CGFloat boxHeight = box - 2 * kPairPad;

    if (gPairWidth.constant != boxWidth) gPairWidth.constant = boxWidth;
    if (gPairHeight.constant != boxHeight) gPairHeight.constant = boxHeight;
    if (!side.superview) side.frame = CGRectMake(0, 0, boxWidth, boxHeight);
    picture.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                               UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    if (CGRectGetWidth(picture.bounds) != size) picture.bounds = CGRectMake(0, 0, size, size);
    CGPoint middle = CGPointMake(CGRectGetMidX(side.bounds), CGRectGetMidY(side.bounds));
    if (!CGPointEqualToPoint(picture.center, middle)) picture.center = middle;
    HSPlaceCapsuleSoon();
    if (picture.layer.cornerRadius != size / 2) picture.layer.cornerRadius = size / 2;
    if (picture.image != gSignImage) picture.image = gSignImage;
    picture.layer.borderColor = (NFBUnifiedBColor() ?: [UIColor systemOrangeColor]).CGColor;
    side.accessibilityLabel = gSignLabel;
    if (created) {
        // The mode came on: B's picture fades in.
        side.alpha = 0.0;
        if (UIAccessibilityIsReduceMotionEnabled()) {
            [UIView animateWithDuration:0.2
                             animations:^{
                                 side.alpha = 1.0;
                             }];
        } else {
            // 7.3.195: B's picture slides out from beside A as the capsule opens.
            side.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(-10, 0), 0.7, 0.7);
            [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0
                                options:UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                                 side.alpha = 1.0;
                                 side.transform = CGAffineTransformIdentity;
                             } completion:nil];
        }
    }
    return YES;
}

static UIImageView* HSSignIn(UIView* container) {
    for (UIView* sub in container.subviews) {
        if (sub.tag == kHomeSignTag && [sub isKindOfClass:[UIImageView class]]) return (UIImageView*)sub;
    }
    return nil;
}

// Puts the sign on, keeps it in place, or takes it off. `recheck` (state
// changes) looks the home question up again and refreshes the look; a plain
// layout pass only reads what is cached.
static void HSApply(UIView* container, BOOL recheck) {
    UIImageView* sign = HSSignIn(container);
    BOOL show = gSignWanted && gSignImage != nil;
    if (show) {
        NSNumber* home = objc_getAssociatedObject(container, kHomeSignIsHomeKey);
        if (recheck || !home) {
            BOOL found = NO;
            BOOL isHome = HSContainerIsHome(container, &found);
            home = found ? @(isHome) : nil;
            objc_setAssociatedObject(container, kHomeSignIsHomeKey, home, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        show = home.boolValue;
    }
    if (!show) {
        if (gPairItem && (!gSignWanted || gPairContainer == container)) {
            HSPairRemove(gSignWanted ? @"not the home button" : @"mode not active");
        }
        if (sign) {
            [sign removeFromSuperview];
            HSLog(@"sign taken off");
        }
        return;
    }
    // The pair first; the corner sign only when the pair cannot be had.
    BOOL paired = NO;
    @try {
        paired = HSPairEnsure(container, recheck);
    } @catch (__unused NSException* exception) {
        gPairFailed = YES;
        paired = NO;
    }
    if (paired) {
        if (sign) {
            [sign removeFromSuperview];
            HSLog(@"corner sign taken off (pair shown)");
        }
        // X's button was laid out: the capsule follows the two pictures.
        HSPlaceCapsuleSoon();
        return;
    }

    // X's own avatar inside the button (DashAvatarImageView : TUIAvatarImageView).
    static Class avatarClass;
    if (!avatarClass) avatarClass = objc_getClass("TUIAvatarImageView");
    CGRect bounds = container.bounds;
    CGRect base = bounds;
    if (avatarClass) {
        for (UIView* sub in container.subviews) {
            if (sub == sign || ![sub isKindOfClass:avatarClass]) continue;
            if (!gSignAvatarClass) gSignAvatarClass = NSStringFromClass([sub class]);
            if (!sub.hidden && sub.frame.size.width >= 16 && sub.frame.size.height >= 16) base = sub.frame;
            break;
        }
    }
    CGFloat size = MIN(base.size.width, base.size.height);
    if (size < 16 || size > 80) {
        // Not laid out yet, or not the small button this was written for.
        if (sign) {
            [sign removeFromSuperview];
            HSLog([NSString stringWithFormat:@"sign taken off, avatar size %.0f", size]);
        }
        return;
    }
    // The dock's proportions: 0.47 of the avatar, 2pt past its corner, but
    // never outside the button itself (the glass platter around it is round).
    CGFloat side = round(size * 0.47);
    BOOL rtl = container.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat x = rtl ? MAX(CGRectGetMinX(base) - 2.0, CGRectGetMinX(bounds))
                    : MIN(CGRectGetMaxX(base) + 2.0, CGRectGetMaxX(bounds)) - side;
    CGFloat y = MIN(CGRectGetMaxY(base) + 2.0, CGRectGetMaxY(bounds)) - side;
    CGRect frame = CGRectMake(x, y, side, side);

    BOOL created = NO;
    if (!sign) {
        sign = [[UIImageView alloc] initWithFrame:frame];
        sign.tag = kHomeSignTag;
        // Never takes a touch: the button's own hit area and tap stay as they are.
        sign.userInteractionEnabled = NO;
        sign.contentMode = UIViewContentModeScaleAspectFill;
        sign.clipsToBounds = YES;
        sign.backgroundColor = [UIColor systemGray4Color];
        sign.layer.borderWidth = 1.5;
        // Read out next to the button; with no action of its own a double tap
        // lands on the button underneath.
        sign.isAccessibilityElement = YES;
        sign.accessibilityTraits = UIAccessibilityTraitImage;
        [container addSubview:sign];
        created = YES;
    }
    if (!CGRectEqualToRect(sign.frame, frame)) sign.frame = frame;
    if (sign.layer.cornerRadius != side / 2.0) sign.layer.cornerRadius = side / 2.0;
    if (sign.image != gSignImage) sign.image = gSignImage;
    if (created || recheck) {
        sign.layer.borderColor = (NFBUnifiedBColor() ?: [UIColor systemOrangeColor]).CGColor;
        sign.accessibilityLabel = gSignLabel;
    }
    if (container.subviews.lastObject != sign) [container bringSubviewToFront:sign];
    if (created) {
        HSLog([NSString stringWithFormat:@"sign put on %@ %@ in %@", NSStringFromClass([container class]),
                                         NSStringFromCGRect(frame), NSStringFromCGRect(bounds)]);
    }
}

// MARK: - State

// Reads the mode again and brings every known button in line with it.
static void HSEvaluate(void) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    gSignEvaluatedAt = now;
    id a = nil;
    id b = nil;
    BOOL wanted = NO;
    @try {
        wanted = NFBUnifiedIsActive() && NFBUnifiedDockPair(&a, &b) && a != nil && b != nil;
    } @catch (__unused NSException* exception) {
        wanted = NO;
    }
    NSString* bID = wanted ? HSUserID(b) : nil;
    if (wanted && bID.length == 0) {
        // B cannot be told: no sign rather than a wrong one.
        wanted = NO;
        if (gSignWanted) HSLog(@"B's user ID not readable, sign off");
    }
    BOOL sameB = (bID == gSignBID) || [bID isEqualToString:gSignBID];
    if (wanted != gSignWanted || (wanted && !sameB)) {
        HSLog([NSString stringWithFormat:@"mode %@ (A %@, B %@)", wanted ? @"active: sign on" : @"not active: sign off",
                                         HSUsername(a) ?: @"-", HSUsername(b) ?: @"-"]);
        if (!sameB) {
            gSignImage = nil;
            gSignImageReal = NO;
            gSignImageTriedAt = 0;
        }
    }
    gSignWanted = wanted;
    gSignBID = wanted ? bID : nil;
    if (wanted) {
        gSignLabel = [NSString stringWithFormat:@"통합 계정, %@, %@", HSUsername(a) ?: @"A", HSUsername(b) ?: @"B"];
        if (!gSignImageReal && (gSignImage == nil || now - gSignImageTriedAt > 5.0)) {
            // The first try also looks at the avatars on screen; later ones only at the file.
            UIImage* picture = HSStoredPicture(bID, gSignImage == nil);
            gSignImageTriedAt = now;
            if (picture) {
                gSignImage = picture;
                gSignImageReal = YES;
                HSLog(@"B's picture found");
            } else if (!gSignImage) {
                gSignImage = HSLetterPicture(NFBUnifiedBColor());
                HSLog(@"B's picture not stored yet, letter shown");
            }
        }
    } else {
        gSignImage = nil;
        gSignImageReal = NO;
        gSignImageTriedAt = 0;
    }
    for (UIView* container in gSignContainers.allObjects) {
        HSApply(container, YES);
    }
}

// Several changes in a row (the defaults notification comes in bursts) are
// answered once.
static void HSScheduleEvaluate(void) {
    if (gSignEvaluatePending) return;
    gSignEvaluatePending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gSignEvaluatePending = NO;
        HSEvaluate();
    });
}

// The account in use is changing: once now, once after X has settled.
static void HSAccountChanged(void) {
    HSScheduleEvaluate();
    if (gSignLatePending) return;
    gSignLatePending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gSignLatePending = NO;
        HSEvaluate();
    });
}

// From the button's layoutSubviews: a flag, a tag lookup, a frame compare.
static void HSContainerLaidOut(UIView* container) {
    if (![NSThread isMainThread]) return;
    // The notifications tab's button is UnifiedNotifications.x's (it is never
    // a home button, so nothing below touches it).
    NFBUnifiedNotificationsAvatarLaidOut(container);
    if (!objc_getAssociatedObject(container, kHomeSignSeenKey)) {
        objc_setAssociatedObject(container, kHomeSignSeenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!gSignContainers) gSignContainers = [NSHashTable weakObjectsHashTable];
        [gSignContainers addObject:container];
        if (!gSignContainerClass) {
            gSignContainerClass = NSStringFromClass([container class]);
            HSLog([NSString stringWithFormat:@"avatar button found: %@", gSignContainerClass]);
        }
        HSScheduleEvaluate();
    } else if (CFAbsoluteTimeGetCurrent() - gSignEvaluatedAt > 2.0) {
        // In case a change came with no notification.
        HSScheduleEvaluate();
    }
    HSApply(container, NO);
}

// MARK: - Debug text (DebugDump.x)

NSString* NFBUnifiedHomeSignDebugText(void) {
    NSMutableString* out = [NSMutableString string];
    [out appendFormat:@"mode tag: %@ | B dot: %@\n", gModeTagNote, gBDotNote];
    [out appendFormat:@"hooks: avatar button layoutSubviews=%@ avatar setAccount:=%@%c", gSignHookContainer ? @"hooked" : @"not found",
                      gSignHookAccount ? @"hooked" : @"not found", 10];
    if (![NSThread isMainThread]) {
        [out appendFormat:@"(not on the main thread, state not read)%c", 10];
        return out;
    }
    NSUInteger alive = 0, home = 0, shown = 0;
    for (UIView* container in gSignContainers.allObjects) {
        alive++;
        if ([objc_getAssociatedObject(container, kHomeSignIsHomeKey) boolValue]) home++;
        UIImageView* sign = HSSignIn(container);
        if (sign) {
            shown++;
            [out appendFormat:@"sign %@ in %@ window=%d%c", NSStringFromCGRect(sign.frame), NSStringFromCGRect(container.bounds),
                              container.window != nil, 10];
        }
    }
    [out appendFormat:@"avatar button: %@ (alive %lu, home %lu) avatar=%@ lastRoot=%@%c", gSignContainerClass ?: @"not seen",
                      (unsigned long)alive, (unsigned long)home, gSignAvatarClass ?: @"-", gSignRootClass ?: @"-", 10];
    [out appendFormat:@"sign: wanted=%d shown=%lu picture=%@ activeNow=%d%c", gSignWanted, (unsigned long)shown,
                      gSignImage ? (gSignImageReal ? @"stored" : @"letter") : @"none", NFBUnifiedIsActive(), 10];
    UIBarButtonItem* pair = gPairItem;
    [out appendFormat:@"pair shown=%d placement=%@ inWindow=%d size=%.0f fellBack=%d (corner sign shown=%lu)%c", pair != nil,
                      pair ? gPairPlacement : (shown ? @"corner sign (fallback)" : @"none"), pair.customView.window != nil,
                      gPairPictureSize, gPairFailed, (unsigned long)shown, 10];
    [out appendFormat:@"glass mode %ld (0 asked, 1 X's one platter, 2 our capsule) capsule: %@; bar glass: %@; X's avatar rect %@ in button %@%c", (long)gPairGlassMode, gPairCapsuleNote, gPairBackgroundNote,
                      NSStringFromCGRect(HSAvatarRectIn(gPairContainer)), NSStringFromCGRect(((UIView*)gPairContainer).bounds), 10];
    if (alive == 0) {
        // Nothing was hooked or laid out: what sits in the navigation bars now,
        // to find the button's class in another X version.
        NSMutableOrderedSet<NSString*>* names = [NSMutableOrderedSet orderedSet];
        for (UIScene* scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow* window in ((UIWindowScene*)scene).windows) {
                EnumerateSubviewsRecursively(window, ^(UIView* view) {
                    if (names.count >= 12) return;
                    NSString* name = NSStringFromClass([view class]);
                    if (![name containsString:@"Avatar"] && ![name containsString:@"ItemWrapperView"]) return;
                    UIView* up = view.superview;
                    while (up && ![up isKindOfClass:[UINavigationBar class]]) up = up.superview;
                    if (!up) return;
                    [names addObject:[NSString stringWithFormat:@"%@ %@ < %@", name, NSStringFromCGSize(view.bounds.size),
                                                                NSStringFromClass([view.superview class])]];
                });
            }
        }
        [out appendFormat:@"candidates in navigation bars: %@%c",
                          names.count ? [names.array componentsJoinedByString:@" | "] : @"(none)", 10];
    }
    for (NSString* line in gSignLog) {
        [out appendFormat:@"  %@%c", line, 10];
    }
    return out;
}

// MARK: - Hooks

%group UnifiedHomeSignContainer

// The tab roots' avatar button view (private Swift class of TwitterDash, 12.44).
%hook _TtC11TwitterDashP33_2246CBD3DAA393F61FAC58CEE75589B426TabRootAvatarContainerView

- (void)layoutSubviews {
    %orig;
    HSContainerLaidOut((UIView*)self);
}

%end

%end

%group UnifiedHomeSignAccount

// The button's avatar is handed its account again when the account in use changes.
%hook _TtC11TwitterDash19DashAvatarImageView

- (void)setAccount:(id)account {
    %orig;
    if ([NSThread isMainThread]) {
        HSAccountChanged();
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            HSAccountChanged();
        });
    }
}

%end

%end

%ctor {
    // Installed only when 12.44's classes and methods are there.
    Class container = objc_getClass("_TtC11TwitterDashP33_2246CBD3DAA393F61FAC58CEE75589B426TabRootAvatarContainerView");
    if (container && class_getInstanceMethod(container, @selector(layoutSubviews)) != NULL) {
        %init(UnifiedHomeSignContainer);
        gSignHookContainer = YES;
    }
    Class avatar = objc_getClass("_TtC11TwitterDash19DashAvatarImageView");
    if (avatar && class_getInstanceMethod(avatar, NSSelectorFromString(@"setAccount:")) != NULL) {
        %init(UnifiedHomeSignAccount);
        gSignHookAccount = YES;
    }
    BOOL hookContainer = gSignHookContainer;
    BOOL hookAccount = gSignHookAccount;
    dispatch_async(dispatch_get_main_queue(), ^{
        HSLog([NSString stringWithFormat:@"hooks: avatar button %@, setAccount: %@", hookContainer ? @"hooked" : @"not found",
                                         hookAccount ? @"hooked" : @"not found"]);
    });
    if (!gSignHookContainer) return;

    NSNotificationCenter* center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification* note) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            HSScheduleEvaluate();
                        });
                    }];
    // queue:nil, never the main queue (7.3.79, 7.3.86); the work hops to main itself.
    [center addObserverForName:NSUserDefaultsDidChangeNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification* note) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            HSScheduleEvaluate();
                        });
                    }];
}
