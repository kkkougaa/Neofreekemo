//
//  HeaderLogoLoading.x
//  NeoFreeBird
//

#import "HookHelpers.h"

// MARK: - The header logo

// Finding the logo in the top bar, for HeaderLyrics.x. (Until 7.3.105 the bird inside the logo
// was swapped for counting dots while the timeline refreshed.)

// Readability.x: notes what the pull looked like, for the shake dump.
extern void NFBNotePullStatus(UIView* control, unsigned long long status);

// The view X's home title plugin hands out (the logo), marked when it is made.
// X 12.44 put it in UIKit's bar (_UINavigationBarTitleControl). From 12.48 X
// draws its own bar (XNavigation's NavigationBarView, NavigationBarTitleView:
// the switch that turned it off, ios_liquid_glass_xnc2_disabled, is gone), so
// the logo is known by this mark instead of by UIKit's classes.
static const void* kHomeLogoKey = &kHomeLogoKey;

BOOL NFBIsHomeLogo(UIView* view) {
    return view && objc_getAssociatedObject(view, kHomeLogoKey) != nil;
}

%hook _TtC11TwitterHome39HomeDefaultNavigationBarTitleViewPlugin

- (UIView*)titleView {
    UIView* titleView = %orig;
    if ([titleView isKindOfClass:[UIImageView class]]) {
        objc_setAssociatedObject(titleView, kHomeLogoKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return titleView;
}

%end

// For the shake dump: where the home logo sits (its superviews' classes).
NSString* NFBHomeLogoDebugText(UIWindow* window) {
    NSMutableString* out = [NSMutableString string];
    NSMutableArray<UIView*>* queue = window ? [NSMutableArray arrayWithObject:window] : [NSMutableArray array];
    NSUInteger marked = 0;
    while (queue.count > 0) {
        UIView* view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (NFBIsHomeLogo(view)) {
            marked++;
            [out appendFormat:@" [%@ %@ hidden=%d alpha=%.2f in", NSStringFromClass(view.class),
                              NSStringFromCGRect([view convertRect:view.bounds toView:window]), view.hidden, view.alpha];
            UIView* up = view.superview;
            for (int i = 0; up && i < 6; i++, up = up.superview) {
                [out appendFormat:@" < %@", NSStringFromClass(up.class)];
            }
            [out appendString:@"]"];
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return [NSString stringWithFormat:@"marked=%lu%@", (unsigned long)marked, out];
}

static BOOL IsShownHeaderLogo(UIView* view) {
    return [view isKindOfClass:[UIImageView class]] && !view.hidden && view.alpha > 0.01 &&
           CGRectGetWidth(view.bounds) <= 80 && CGRectGetWidth(view.bounds) >= 24 &&
           (NFBIsHomeLogo(view) ||
            [NSStringFromClass([view.superview.superview class]) containsString:@"NavigationBarTitleControl"]);
}

static UIImageView* FindHeaderLogo(UIWindow* window) {
    NSMutableArray<UIView*>* queue = window ? [NSMutableArray arrayWithObject:window] : [NSMutableArray array];
    while (queue.count > 0) {
        UIView* view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (IsShownHeaderLogo(view)) {
            return (UIImageView*)view;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

// Asked for up to ten times a second (the lyrics), and a search walks every view on screen.
// The logo found is used again while it still fits, and looked for afresh every 2 seconds;
// "not on this screen" is believed for just under a second.
UIImageView* HeaderLogoInWindow(UIWindow* window) {
    static __weak UIImageView* last;
    static __weak UIWindow* lastWindow;
    static CFAbsoluteTime lookedAt;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    UIImageView* known = last;
    if (window && lastWindow == window && now >= lookedAt) {
        if (known && known.window == window && IsShownHeaderLogo(known) && now - lookedAt < 2) {
            return known;
        }
        if (!known && now - lookedAt < 0.9) {
            return nil;
        }
    }
    known = FindHeaderLogo(window);
    last = known;
    lastWindow = window;
    lookedAt = now;
    return known;
}

UIWindow* NFBKeyWindow(void) {
    for (UIScene* scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        for (UIWindow* window in ((UIWindowScene*)scene).windows) {
            if (window.isKeyWindow) {
                return window;
            }
        }
    }
    return nil;
}

%hook TFNPullToRefreshControl

- (void)_setStatus:(unsigned long long)status fromScrolling:(BOOL)fromScrolling {
    %orig;
    NFBNotePullStatus(self, status);
}

%end
