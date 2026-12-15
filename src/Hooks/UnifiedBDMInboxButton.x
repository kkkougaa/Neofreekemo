//
//  UnifiedBDMInboxButton.x
//  NeoFreeBird
//
//  7.3.219: where B's DMs open from. 7.3.218 put it on a long press of B's
//  picture next to the home avatar; the user wanted it on the Messages tab
//  instead. So the Messages tab's top bar gets B's picture as one more button
//  (next to X's own buttons on the right); a tap opens B's DMs on the web
//  (UnifiedBDMWeb.x, kept apart from A). The profile message button's B row
//  stays as it was.
//
//  Which screen: X 12.48 (class-dump.yml) has two inbox screens,
//  _TtC14T1TwitterSwift19XChatViewController (XChat, with inbox content
//  plugins) and _TtC7DMInbox19InboxViewController. Which one the Messages tab
//  shows on this phone was not seen, so both are handled. The button goes on
//  the navigation stack's first screen only (the inbox), never on a
//  conversation pushed over it, into that screen's navigationItem the way
//  UnifiedHomeSign.x puts B's picture on home.

#import "HookHelpers.h"

extern BOOL NFBUnifiedBDMWebEnabled(void);
extern BOOL NFBUnifiedOpenBDMWeb(NSString* recipientID);
extern id NFBUnifiedVerifiedB(void);
extern UIImage* NFBUnifiedAccountPicture(id account, CGFloat side);
extern UIColor* NFBUnifiedBColor(void);

static const void* kInboxItemKey = &kInboxItemKey;  // on the inbox screen: our item
static const void* kInboxCheckedKey = &kInboxCheckedKey;
static const void* kInboxRetryKey = &kInboxRetryKey;      // a retry is already waiting
static const void* kInboxWaitBKey = &kInboxWaitBKey;      // retries spent waiting for B
static NSString* gInboxNote = @"never seen";

@interface NFBBDMInboxTarget : NSObject
+ (instancetype)shared;
- (void)tapped:(UIButton*)sender;
@end

@implementation NFBBDMInboxTarget
+ (instancetype)shared {
    static NFBBDMInboxTarget* target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        target = [NFBBDMInboxTarget new];
    });
    return target;
}
- (void)tapped:(UIButton*)sender {
    if (!NFBUnifiedBDMWebEnabled()) return;
    gInboxNote = @"tapped";
    NFBUnifiedOpenBDMWeb(nil);
}
@end

// The inbox screen whose navigationItem shows: the stack's first screen.
static UIViewController* InboxRoot(UIViewController* controller) {
    UINavigationController* navigation = controller.navigationController;
    UIViewController* root = navigation.viewControllers.firstObject;
    if (!root) return nil;
    for (UIViewController* cursor = controller; cursor; cursor = cursor.parentViewController) {
        if (cursor == root) return root;
    }
    return nil;
}

static UIBarButtonItem* MakeItem(void) {
    UIButton* button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(0, 0, 32, 32);
    button.accessibilityLabel = @"B 계정 DM 웹으로 열기";
    UIImageView* picture = [[UIImageView alloc] initWithFrame:CGRectMake(3, 3, 26, 26)];
    picture.contentMode = UIViewContentModeScaleAspectFill;
    picture.clipsToBounds = YES;
    picture.layer.cornerRadius = 13;
    picture.layer.borderWidth = 1.5;
    picture.layer.borderColor = (NFBUnifiedBColor() ?: [UIColor systemOrangeColor]).CGColor;
    picture.backgroundColor = [UIColor systemGray4Color];
    picture.userInteractionEnabled = NO;
    UIImage* image = NFBUnifiedAccountPicture(NFBUnifiedVerifiedB(), 52);
    if (image) {
        picture.image = image;
    } else {
        UILabel* letter = [[UILabel alloc] initWithFrame:picture.bounds];
        letter.text = @"B";
        letter.textAlignment = NSTextAlignmentCenter;
        letter.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        letter.textColor = [UIColor labelColor];
        [picture addSubview:letter];
    }
    [button addSubview:picture];
    [button addTarget:[NFBBDMInboxTarget shared] action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    UIBarButtonItem* item = [[UIBarButtonItem alloc] initWithCustomView:button];
    if (@available(iOS 26.0, *)) {
        SEL hide = NSSelectorFromString(@"setHidesSharedBackground:");
        if ([item respondsToSelector:hide]) ((void (*)(id, SEL, BOOL))objc_msgSend)(item, hide, YES);
    }
    return item;
}

static void EnsureInboxItem(UIViewController* controller);

// 7.3.225: the user saw the B button missing until the side drawer was opened
// and closed. A put-back skipped by the once-a-second limit (or a B not yet
// loaded) waited for the next layout pass, and on a still screen none came.
// Now such a skip asks again by itself once the second is up.
static void ScheduleInboxRetry(UIViewController* root, NSTimeInterval delay) {
    if (!root || objc_getAssociatedObject(root, kInboxRetryKey)) return;
    objc_setAssociatedObject(root, kInboxRetryKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController* weakRoot = root;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.05, delay) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController* strongRoot = weakRoot;
        if (!strongRoot) return;
        objc_setAssociatedObject(strongRoot, kInboxRetryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!strongRoot.viewIfLoaded.window) return;  // not on screen; viewWillAppear covers the return
        EnsureInboxItem(strongRoot);
    });
}

static void EnsureInboxItem(UIViewController* controller) {
    if (![NSThread isMainThread]) return;
    UIViewController* root = InboxRoot(controller);
    if (!root) return;
    UINavigationItem* navigationItem = root.navigationItem;
    UIBarButtonItem* ours = objc_getAssociatedObject(root, kInboxItemKey);
    NSArray<UIBarButtonItem*>* items = navigationItem.rightBarButtonItems ?: @[];
    BOOL enabled = NFBUnifiedBDMWebEnabled();
    if (enabled && ours && [items containsObject:ours]) return;  // the usual case, every layout pass
    BOOL wanted = enabled && NFBUnifiedVerifiedB() != nil;
    if (enabled && !wanted) {
        // B may still be loading: look again a few times.
        NSInteger tries = [objc_getAssociatedObject(root, kInboxWaitBKey) integerValue];
        if (tries < 10) {
            objc_setAssociatedObject(root, kInboxWaitBKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ScheduleInboxRetry(root, 1.0);
        }
    }
    if (!wanted) {
        if (ours && [items containsObject:ours]) {
            NSMutableArray* kept = [items mutableCopy];
            [kept removeObject:ours];
            navigationItem.rightBarButtonItems = kept;
            gInboxNote = @"taken off (switched off or B not signed in)";
        }
        return;
    }
    if (ours && [items containsObject:ours]) return;
    // X sets its own items again now and then; put ours back, at most once a second.
    NSNumber* last = objc_getAssociatedObject(root, kInboxCheckedKey);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (last && now - last.doubleValue < 1.0) {
        ScheduleInboxRetry(root, 1.0 - (now - last.doubleValue) + 0.05);
        return;
    }
    objc_setAssociatedObject(root, kInboxCheckedKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!ours) {
        ours = MakeItem();
        objc_setAssociatedObject(root, kInboxItemKey, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray* withOurs = [items mutableCopy];
    [withOurs addObject:ours];  // the last right item stands leftmost of X's right-hand buttons
    @try {
        navigationItem.rightBarButtonItems = withOurs;
        // X may set its own items again right after (while the screen appears);
        // look once more after that.
        ScheduleInboxRetry(root, 1.1);
        gInboxNote = [NSString stringWithFormat:@"on %@ (%lu of X's buttons beside it)", NSStringFromClass([root class]), (unsigned long)items.count];
    } @catch (NSException* exception) {
        gInboxNote = [NSString stringWithFormat:@"putting it on threw %@", exception.name];
    }
}

NSString* NFBUnifiedBDMInboxDebug(void) {
    return gInboxNote;
}

%hook _TtC14T1TwitterSwift19XChatViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    EnsureInboxItem((UIViewController*)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    objc_setAssociatedObject((UIViewController*)self, kInboxWaitBKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    EnsureInboxItem((UIViewController*)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    EnsureInboxItem((UIViewController*)self);
}
%end

%hook _TtC7DMInbox19InboxViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    EnsureInboxItem((UIViewController*)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    objc_setAssociatedObject((UIViewController*)self, kInboxWaitBKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    EnsureInboxItem((UIViewController*)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    EnsureInboxItem((UIViewController*)self);
}
%end

%ctor {
    %init;
}
