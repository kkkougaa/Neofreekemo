//
//  KemoUnifiedSettingsViewController.m
//  NeoFreeBird
//

#import "Settings/Pages/KemoUnifiedSettingsViewController.h"
#import "Core/BHTBundle.h"
#import "Core/BHTSettings.h"

// The pickers are shared with the account dock's sheet (UnifiedQuickSettings.x).
extern void NFBUnifiedPickAccount(BOOL isA, void (^changed)(void));
extern void NFBUnifiedPickBColor(void (^changed)(void));
extern void NFBShowAccountOrderEditor(void);
extern UIColor* NFBUnifiedBColor(void);

UIImage* NFBUnifiedSettingsIcon(CGFloat side, UIColor* glyph) {
    UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext* context) {
        CGFloat r = side * 0.30;
        CGFloat line = MAX(1.5, side / 14);
        [glyph setStroke];
        UIBezierPath* a = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(line, side * 0.18, r * 2, r * 2)];
        a.lineWidth = line;
        [a stroke];
        UIBezierPath* b = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(side - r * 2 - line, side * 0.82 - r * 2, r * 2, r * 2)];
        b.lineWidth = line;
        [[NFBUnifiedBColor() colorWithAlphaComponent:0.25] setFill];
        [b fill];
        [NFBUnifiedBColor() setStroke];
        [b stroke];
    }];
}

// A small drawing of what the mode does: two accounts' timelines into one
// list, B's tweet with its ring, coloured name and right-hand strip.
static UIImage* PreviewPicture(CGFloat width, UITraitCollection* traits) {
    CGFloat height = 150;
    UIColor* bColor = NFBUnifiedBColor();
    UIColor* card = [[UIColor secondarySystemBackgroundColor] resolvedColorWithTraitCollection:traits];
    UIColor* ink = [[UIColor labelColor] resolvedColorWithTraitCollection:traits];
    UIColor* faint = [[UIColor tertiaryLabelColor] resolvedColorWithTraitCollection:traits];
    UIColor* aColor = [[UIColor systemGrayColor] resolvedColorWithTraitCollection:traits];
    UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(width, height)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext* context) {
        CGFloat x = 16, w = width - 32;
        UIBezierPath* back = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, 8, w, height - 16) cornerRadius:18];
        [card setFill];
        [back fill];
        // Left: the two accounts.
        CGFloat cx = x + 34;
        void (^circle)(CGPoint, CGFloat, UIColor*, NSString*) = ^(CGPoint c, CGFloat r, UIColor* color, NSString* letter) {
            UIBezierPath* p = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(c.x - r, c.y - r, r * 2, r * 2)];
            [color setFill];
            [p fill];
            NSDictionary* attrs = @{
                NSFontAttributeName : [UIFont systemFontOfSize:r weight:UIFontWeightHeavy],
                NSForegroundColorAttributeName : UIColor.whiteColor
            };
            CGSize size = [letter sizeWithAttributes:attrs];
            [letter drawAtPoint:CGPointMake(c.x - size.width / 2, c.y - size.height / 2) withAttributes:attrs];
        };
        circle(CGPointMake(cx, 48), 16, aColor, @"A");
        circle(CGPointMake(cx, 104), 16, bColor, @"B");
        // Arrows into the list.
        [faint setStroke];
        UIBezierPath* arrow = [UIBezierPath bezierPath];
        arrow.lineWidth = 1.5;
        [arrow moveToPoint:CGPointMake(cx + 22, 48)];
        [arrow addQuadCurveToPoint:CGPointMake(cx + 52, 76) controlPoint:CGPointMake(cx + 44, 50)];
        [arrow moveToPoint:CGPointMake(cx + 22, 104)];
        [arrow addQuadCurveToPoint:CGPointMake(cx + 52, 76) controlPoint:CGPointMake(cx + 44, 102)];
        [arrow stroke];
        // Right: the merged list, three rows, the middle one B's.
        CGFloat lx = cx + 62, lw = x + w - 14 - lx;
        for (NSInteger i = 0; i < 3; i++) {
            CGFloat y = 22 + i * 38;
            BOOL isB = i == 1;
            CGRect row = CGRectMake(lx, y, lw, 32);
            UIBezierPath* rowPath = [UIBezierPath bezierPathWithRoundedRect:row cornerRadius:8];
            [[ink colorWithAlphaComponent:0.04] setFill];
            [rowPath fill];
            CGPoint face = CGPointMake(lx + 16, y + 16);
            UIBezierPath* avatar = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(face.x - 9, face.y - 9, 18, 18)];
            [(isB ? [bColor colorWithAlphaComponent:0.35] : [aColor colorWithAlphaComponent:0.45]) setFill];
            [avatar fill];
            if (isB) {
                UIBezierPath* ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(face.x - 12, face.y - 12, 24, 24)];
                ring.lineWidth = 2;
                [bColor setStroke];
                [ring stroke];
                [bColor setFill];
                UIRectFill(CGRectMake(CGRectGetMaxX(row) - 4, y, 4, 32));
            }
            [(isB ? bColor : [ink colorWithAlphaComponent:0.7]) setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(lx + 34, y + 8, MIN(70, lw * 0.35), 6) cornerRadius:3] fill];
            [[ink colorWithAlphaComponent:0.18] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(lx + 34, y + 19, lw - 50, 5) cornerRadius:2.5] fill];
        }
    }];
}

@implementation KemoUnifiedSettingsViewController

- (NSString*)pageKey {
    return @"kemo_unified";
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self updateHeader];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
    [self updateHeader];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIImageView* header = (UIImageView*)self.tableView.tableHeaderView;
    if ([header isKindOfClass:[UIImageView class]] && fabs(header.bounds.size.width - self.tableView.bounds.size.width) > 0.5) {
        [self updateHeader];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection*)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateHeader];
}

- (void)updateHeader {
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width < 100) return;
    UIImageView* header = [[UIImageView alloc] initWithImage:PreviewPicture(width, self.traitCollection)];
    header.frame = CGRectMake(0, 0, width, 150);
    header.contentMode = UIViewContentModeCenter;
    header.isAccessibilityElement = YES;
    header.accessibilityLabel = [[BHTBundle sharedBundle] localizedStringForKey:@"KEMO_UNIFIED_PAGE_SUBTITLE"];
    self.tableView.tableHeaderView = header;
}

// Account B of the A/B unified timeline. A is whichever account is active.
- (void)pickUnifiedAccountA:(NSDictionary*)sender {
    __weak typeof(self) weakSelf = self;
    NFBUnifiedPickAccount(YES, ^{
        [weakSelf.tableView reloadData];
    });
}

- (void)pickUnifiedAccountB:(NSDictionary*)sender {
    __weak typeof(self) weakSelf = self;
    NFBUnifiedPickAccount(NO, ^{
        [weakSelf.tableView reloadData];
    });
}

- (void)openUnifiedDockOrder:(NSDictionary*)sender {
    NFBShowAccountOrderEditor();
}

- (void)pickUnifiedBColor:(NSDictionary*)sender {
    __weak typeof(self) weakSelf = self;
    NFBUnifiedPickBColor(^{
        [weakSelf.tableView reloadData];
        [weakSelf updateHeader];
    });
}

@end
