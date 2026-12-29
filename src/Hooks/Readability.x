//
//  Readability.x
//  NeoFreeBird
//

#import <QuartzCore/QuartzCore.h>
#import "HookHelpers.h"

// MARK: - Easier reading in the timeline and notifications
// Switch:
//
//  - kemo_dim_actions: the reply / repost / like / views row is faded, so the
//    numbers no longer pull the eye away from the text.
//
// 7.3.86-7.3.105 also drew every row of the home timeline and the
// notifications on a rounded card (kemo_timeline_cards, kemo_notification_cards)
// with a settings page for the card's look and for the sizes of the text, the
// name line and the avatar. All of that was taken out in 7.3.106 at the user's
// wish: rows are X's own again, and nothing here touches X's layout metrics,
// row heights, backgrounds, dividers, thread lines, fonts or the name line.

static NSString* const kDimKey = @"kemo_dim_actions";

static const CGFloat kDimAlpha = 0.6;   // 0.45 until 7.3.98: the counts were hard to read

// The switches, read once and refreshed when settings change (the hooks run a lot).
static BOOL gDimOn;

static void RefreshOnScreen(void);

static void ReadSwitches(void) {
    static BOOL read = NO;
    BOOL dim = [BHTSettings boolForKey:kDimKey];
    BOOL changed = read && dim != gDimOn;
    gDimOn = dim;
    read = YES;
    if (changed) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RefreshOnScreen();
        });
    }
}

// For the shake dump.
static NSString* gPullLog = @"(no pull yet)";

NSString* NFBReadabilityDebugText(void) {
    return [NSString stringWithFormat:@"dim=%d\npull: %@", gDimOn, gPullLog];
}

static void RefreshViews(UIView* view, int depth) {
    if (depth > 40) {
        return;
    }
    if ([NSStringFromClass(view.class) isEqualToString:@"T1StandardStatusView"]) {
        [view setNeedsLayout];
    }
    for (UIView* sub in view.subviews) {
        RefreshViews(sub, depth + 1);
    }
}

static void RefreshOnScreen(void) {
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        for (UIWindow* window in ((UIWindowScene*)scene).windows) {
            RefreshViews(window, 0);
        }
    }
}

static const void* kDimmedKey = &kDimmedKey;

// MARK: The faded action row
// The row is faded button by button, and a like or a repost the reader has
// made keeps its full colour (X paints it pink or green), so it still shows.
// A tap on the row looks again shortly after, once X has recoloured it.

// The theme colour, which untouched icons could inherit; never taken as "done".
static CGFloat gAccentHue = -1;

static BOOL IsDoneColor(UIColor* color, UITraitCollection* traits) {
    if (!color) {
        return NO;
    }
    CGFloat h = 0, sat = 0, b = 0, a = 0;
    UIColor* resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    if (![resolved getHue:&h saturation:&sat brightness:&b alpha:&a]) {
        return NO;
    }
    if (sat < 0.4 || b < 0.3 || a < 0.3) {
        return NO;
    }
    if (gAccentHue >= 0 && fabs(h - gAccentHue) < 0.015) {
        return NO;
    }
    BOOL pink = h > 0.85 || h < 0.02;   // like
    BOOL green = h > 0.30 && h < 0.48;  // repost
    return pink || green;
}

static BOOL LayerIsDone(CALayer* layer, int depth) {
    if (depth > 6) {
        return NO;
    }
    if ([layer isKindOfClass:[CAShapeLayer class]]) {
        CAShapeLayer* shape = (CAShapeLayer*)layer;
        for (id cg in @[ (__bridge id)shape.fillColor ?: [NSNull null], (__bridge id)shape.strokeColor ?: [NSNull null] ]) {
            if (cg != [NSNull null] && IsDoneColor([UIColor colorWithCGColor:(__bridge CGColorRef)cg], nil)) {
                return YES;
            }
        }
    }
    for (CALayer* sub in layer.sublayers) {
        if (LayerIsDone(sub, depth + 1)) {
            return YES;
        }
    }
    return NO;
}

static BOOL ActionIsDone(UIView* view, int depth) {
    if (depth > 6 || view.hidden) {
        return NO;
    }
    UITraitCollection* traits = view.traitCollection;
    if ([view isKindOfClass:[UILabel class]] && IsDoneColor(((UILabel*)view).textColor, traits)) {
        return YES;
    }
    if ([view isKindOfClass:[UIImageView class]] && ((UIImageView*)view).image &&
        IsDoneColor(view.tintColor, traits) &&
        ((UIImageView*)view).image.renderingMode != UIImageRenderingModeAlwaysOriginal) {
        return YES;
    }
    if ([view isKindOfClass:[UIButton class]] && IsDoneColor([(UIButton*)view titleColorForState:UIControlStateNormal], traits)) {
        return YES;
    }
    // Lottie and other drawn icons.
    if (view.subviews.count == 0 && LayerIsDone(view.layer, 0)) {
        return YES;
    }
    for (UIView* sub in view.subviews) {
        if (ActionIsDone(sub, depth + 1)) {
            return YES;
        }
    }
    return NO;
}

static void DimActions(UIView* actions);

@interface NFBActionTapWatcher : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
@end

@implementation NFBActionTapWatcher

+ (instancetype)shared {
    static NFBActionTapWatcher* watcher;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        watcher = [NFBActionTapWatcher new];
    });
    return watcher;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer*)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)other {
    return YES;
}

- (void)tapped:(UITapGestureRecognizer*)tap {
    __weak UIView* actions = tap.view;
    for (NSNumber* delay in @[ @0.15, @0.6, @1.2 ]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           if (actions) {
                               DimActions(actions);
                           }
                       });
    }
}

@end

static const void* kTapWatcherKey = &kTapWatcherKey;

static void DimActions(UIView* actions) {
    // The buttons: below any single-child wrappers, the views side by side.
    UIView* row = actions;
    for (int i = 0; i < 4 && row.subviews.count == 1; i++) {
        row = row.subviews.firstObject;
    }
    if (gDimOn) {
        CGFloat h = 0, sat = 0, b = 0, a = 0;
        gAccentHue = [CurrentAccentColor() getHue:&h saturation:&sat brightness:&b alpha:&a] ? h : -1;
        if (actions.alpha < 1) {
            actions.alpha = 1.0; // 7.3.86-7.3.91 faded the whole row
        }
        for (UIView* button in row.subviews) {
            CGFloat alpha = ActionIsDone(button, 0) ? 1.0 : kDimAlpha;
            if (button.alpha != alpha) {
                button.alpha = alpha;
            }
        }
        objc_setAssociatedObject(actions, kDimmedKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!objc_getAssociatedObject(actions, kTapWatcherKey)) {
            UITapGestureRecognizer* tap = [[UITapGestureRecognizer alloc] initWithTarget:[NFBActionTapWatcher shared]
                                                                                  action:@selector(tapped:)];
            tap.cancelsTouchesInView = NO;
            tap.delaysTouchesEnded = NO;
            tap.delegate = [NFBActionTapWatcher shared];
            [actions addGestureRecognizer:tap];
            objc_setAssociatedObject(actions, kTapWatcherKey, tap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else {
        UIView* dimmed = objc_getAssociatedObject(actions, kDimmedKey);
        if (dimmed) {
            for (UIView* button in dimmed.subviews) {
                button.alpha = 1.0;
            }
            actions.alpha = 1.0;
            objc_setAssociatedObject(actions, kDimmedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

void NFBDimActionsAfterLayout(UIView* tweet) {
    UIView* actions = [tweet respondsToSelector:@selector(visibleInlineActionsView)]
                          ? [(T1StandardStatusView*)tweet visibleInlineActionsView]
                          : nil;
    if (actions) {
        DimActions(actions);
    }
}

// MARK: Pull to refresh
// Nothing here adds to, moves or hooks the refresh control (the pill behind
// X's spinner of 7.3.90-7.3.96 is gone). What a pull looked like the moment
// the refresh started is noted for the dump (read only, called from
// HeaderLogoLoading.x's hook), in case the top bar or the spinner is wrong.

static UIView* FindSpinner(UIView* view, int depth) {
    if (depth > 8) {
        return nil;
    }
    for (UIView* sub in view.subviews) {
        NSString* name = NSStringFromClass(sub.class);
        if ([sub isKindOfClass:[UIActivityIndicatorView class]] || [name containsString:@"Spinner"] ||
            [name containsString:@"ActivityIndicator"] || [name containsString:@"Loading"]) {
            return sub;
        }
        UIView* found = FindSpinner(sub, depth + 1);
        if (found) {
            return found;
        }
    }
    return nil;
}

void NFBNotePullStatus(UIView* control, unsigned long long status) {
    if (status != 1 || !control.window) {
        return;
    }
    UIWindow* window = control.window;
    NSMutableString* chain = [NSMutableString string];
    int depth = 0;
    for (UIView* up = control.superview; up && depth < 6; up = up.superview, depth++) {
        [chain appendFormat:@" < %@%@", NSStringFromClass(up.class), depth == 0 ? NSStringFromCGRect(up.frame) : @""];
    }
    NSArray<UIView*>* siblings = control.superview.subviews;
    NSMutableString* above = [NSMutableString string];
    NSUInteger index = [siblings indexOfObject:control];
    for (NSUInteger i = index == NSNotFound ? siblings.count : index + 1; i < siblings.count && i < index + 5; i++) {
        UIView* view = siblings[i];
        [above appendFormat:@" %@%@a=%.1f%@", NSStringFromClass(view.class), NSStringFromCGRect(view.frame), view.alpha,
                            view.hidden ? @"(hidden)" : @""];
    }
    SEL savedSelector = NSSelectorFromString(@"savedScrollView");
    NSMethodSignature* savedSignature =
        [control respondsToSelector:savedSelector] ? [control methodSignatureForSelector:savedSelector] : nil;
    UIScrollView* scroll = (savedSignature && savedSignature.methodReturnType[0] == '@')
                               ? ((id (*)(id, SEL))objc_msgSend)(control, savedSelector)
                               : nil;
    if (![scroll isKindOfClass:[UIScrollView class]]) {
        scroll = nil;
    }
    UIView* spinner = FindSpinner(control, 0);
    // The top bar, to see whether it moved with the pull.
    UIView* bar = nil;
    NSMutableArray<UIView*>* queue = [NSMutableArray arrayWithObject:window];
    NSUInteger budget = 600;
    while (queue.count > 0 && budget-- > 0 && !bar) {
        UIView* view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        NSString* name = NSStringFromClass(view.class);
        if ([name containsString:@"XNavigation"] && [name hasSuffix:@"Bar"]) {
            bar = view;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    gPullLog = [NSString
        stringWithFormat:@"control %@ inWindow=%@ a=%.2f hidden=%d index=%lu/%lu%@ | above:%@ | scroll=%@ offset=%.0f inset=%@ bg=%d | "
                         @"spinner=%@ %@ a=%.2f hidden=%d | bar=%@ inWindow=%@",
                         NSStringFromCGRect(control.frame),
                         NSStringFromCGRect([control convertRect:control.bounds toView:window]), control.alpha,
                         control.hidden, (unsigned long)index, (unsigned long)siblings.count, chain, above,
                         scroll ? NSStringFromClass(scroll.class) : @"-", scroll.contentOffset.y,
                         NSStringFromUIEdgeInsets(scroll.adjustedContentInset), scroll.backgroundColor != nil,
                         spinner ? NSStringFromClass(spinner.class) : @"-",
                         spinner ? NSStringFromCGRect([spinner convertRect:spinner.bounds toView:window]) : @"",
                         spinner.alpha, spinner.hidden, bar ? NSStringFromClass(bar.class) : @"-",
                         bar ? NSStringFromCGRect([bar convertRect:bar.bounds toView:window]) : @""];
}

%ctor {
    dispatch_async(dispatch_get_main_queue(), ^{
        ReadSwitches();
    });
    // Never the main queue here (7.3.86 hung on the splash screen, as 7.3.79 did):
    // X changes defaults from background threads during launch while the main
    // thread waits on them, and a main-queue observer makes that thread wait for
    // the main thread in turn. Reading the switches is safe on any thread; a
    // change hops to the main thread on its own.
    [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
                                                      object:nil
                                                       queue:nil
                                                  usingBlock:^(NSNotification* note) {
                                                      ReadSwitches();
                                                  }];
    %init;
}
