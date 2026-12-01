//
//  HeaderLogoLoading.x
//  NeoFreeBird
//

#import "HookHelpers.h"

// MARK: - The header logo

// Finding the logo in the top bar and drawing it from the bundled SVGs, for
// the header bubble and the logo menu. (Until 7.3.105 the bird inside the logo
// was swapped for counting dots while the timeline refreshed.)

// Readability.x: notes what the pull looked like, for the shake dump.
extern void NFBNotePullStatus(UIView* control, unsigned long long status);

static const CGFloat kLogoViewBox = 1024.0;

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

UIImageView* HeaderLogoInWindow(UIWindow* window) {
    NSMutableArray<UIView*>* queue = [NSMutableArray arrayWithObject:window];
    while (queue.count > 0) {
        UIView* view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([view isKindOfClass:[UIImageView class]] && !view.hidden && view.alpha > 0.01 &&
            CGRectGetWidth(view.bounds) <= 80 && CGRectGetWidth(view.bounds) >= 24 &&
            (NFBIsHomeLogo(view) ||
             [NSStringFromClass([view.superview.superview class]) containsString:@"NavigationBarTitleControl"])) {
            return (UIImageView*)view;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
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

// The logo without its bird: the bundled SVG is plain polygons (M x y x y ... Z, even-odd).
UIImage* NFBRenderLogoSVG(NSString* fileName, CGSize size, UIColor* color) {
    NSURL* url = [[BHTBundle sharedBundle] pathForFile:fileName];
    NSString* svg = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] : nil;
    NSRange start = [svg rangeOfString:@" d=\""];
    if (start.location == NSNotFound) {
        return nil;
    }
    NSString* rest = [svg substringFromIndex:NSMaxRange(start)];
    NSRange end = [rest rangeOfString:@"\""];
    if (end.location == NSNotFound) {
        return nil;
    }
    NSString* data = [rest substringToIndex:end.location];

    UIBezierPath* path = [UIBezierPath bezierPath];
    path.usesEvenOddFillRule = YES;
    NSScanner* scanner = [NSScanner scannerWithString:data];
    BOOL open = NO;
    while (!scanner.isAtEnd) {
        if ([scanner scanString:@"M" intoString:nil]) {
            double x = 0, y = 0;
            if ([scanner scanDouble:&x] && [scanner scanDouble:&y]) {
                [path moveToPoint:CGPointMake(x, y)];
                open = YES;
            }
        } else if ([scanner scanString:@"Z" intoString:nil]) {
            [path closePath];
            open = NO;
        } else {
            double x = 0, y = 0;
            if ([scanner scanDouble:&x] && [scanner scanDouble:&y]) {
                if (open) {
                    [path addLineToPoint:CGPointMake(x, y)];
                }
            } else {
                scanner.scanLocation += 1;
            }
        }
    }

    CGFloat scale = size.width / kLogoViewBox;
    UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat preferredFormat];
    UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext* context) {
        CGContextScaleCTM(context.CGContext, scale, scale);
        [color setFill];
        [path fill];
    }];
}

%hook TFNPullToRefreshControl

- (void)_setStatus:(unsigned long long)status fromScrolling:(BOOL)fromScrolling {
    %orig;
    NFBNotePullStatus(self, status);
}

%end
