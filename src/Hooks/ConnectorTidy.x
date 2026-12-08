//
//  ConnectorTidy.x
//  NeoFreeBird
//
//  7.3.185 (the user: a conversation's connecting line is sometimes drawn
//  over a profile picture, or looks cut or doubled). X lays its lines out for
//  the avatar it expects: CompactMedia.x keeps the avatar at full size where
//  X would shrink it for a wide photo strip, and the row's own lines
//  (T1StatusCell) are laid out before the tweet inside it. So after a tweet
//  is laid out, a line that runs into its avatar stops at the avatar's edge,
//  and the lines are put below the avatar. Nothing is hidden or added: only
//  the parts that cross the avatar are cut. The shake dump shows what was cut.
//

#import <objc/runtime.h>
#import <UIKit/UIKit.h>

UIView* NFBUnifiedPlaceAvatarRing(UIView* statusView, UIView* avatar);

static NSUInteger gTidyTrimmed;
static NSUInteger gTidyRaised;
static NSMutableArray<NSString*>* gTidySamples;

static UIView* FindAvatar(UIView* root, Class avatarClass, NSUInteger depth) {
    if (depth > 6) return nil;
    for (UIView* child in root.subviews) {
        if ([child isKindOfClass:avatarClass] && !child.hidden && child.alpha > 0.01) return child;
        UIView* found = FindAvatar(child, avatarClass, depth + 1);
        if (found) return found;
    }
    return nil;
}

// A thin upright line: X's lines are 2 pt wide.
static BOOL IsLine(UIView* view) {
    CGRect frame = view.frame;
    return !view.hidden && CGRectGetWidth(frame) > 0 && CGRectGetWidth(frame) <= 3 &&
           CGRectGetHeight(frame) > CGRectGetWidth(frame) * 2;
}

static void NoteSample(NSString* text) {
    if (!gTidySamples) gTidySamples = [NSMutableArray array];
    [gTidySamples addObject:text];
    if (gTidySamples.count > 6) [gTidySamples removeObjectAtIndex:0];
}

// Cuts `line` where it crosses the avatar (`face`, in window space).
static void TrimLine(UIView* line, CGRect face, NSString* where) {
    if (!line.superview) return;
    CGRect lineRect = [line.superview convertRect:line.frame toView:nil];
    CGRect overlap = CGRectIntersection(CGRectInset(face, 0, 1), lineRect);
    if (CGRectIsNull(overlap) || CGRectGetHeight(overlap) < 1) return;
    CGRect frame = line.frame;
    const CGFloat gap = 2;
    CGRect faceHere = [line.superview convertRect:face fromView:nil];
    CGFloat lineMid = CGRectGetMidY(frame);
    if (lineMid >= CGRectGetMidY(faceHere)) {
        // The line comes from below (to the next tweet): it starts under the avatar.
        CGFloat top = CGRectGetMaxY(faceHere) + gap;
        if (top >= CGRectGetMaxY(frame)) return;
        frame.size.height = CGRectGetMaxY(frame) - top;
        frame.origin.y = top;
    } else {
        // The line comes from above (the tweet before): it ends over the avatar.
        CGFloat bottom = CGRectGetMinY(faceHere) - gap;
        if (bottom <= CGRectGetMinY(frame)) return;
        frame.size.height = bottom - CGRectGetMinY(frame);
    }
    gTidyTrimmed++;
    NoteSample([NSString stringWithFormat:@"%@ %@ %@ -> %@ (avatar %@)", where, NSStringFromClass(line.class),
                                          NSStringFromCGRect(line.frame), NSStringFromCGRect(frame),
                                          NSStringFromCGRect(faceHere)]);
    line.frame = frame;
}

static void TidyConnectors(UIView* statusView) {
    static Class avatarClass;
    if (!avatarClass) avatarClass = objc_getClass("T1TappableStatusFleetLineItemView");
    if (!avatarClass || !statusView.window) return;
    UIView* avatar = FindAvatar(statusView, avatarClass, 0);
    // 7.3.189: B's ring round the picture (UnifiedTimeline.x); lines stop at it.
    UIView* ring = NFBUnifiedPlaceAvatarRing(statusView, avatar);
    if (!avatar) return;
    UIView* faceView = ring ?: avatar;
    CGRect face = [faceView.superview convertRect:faceView.frame toView:nil];
    if (CGRectIsEmpty(face)) return;

    // The tweet's own lines (T1StandardStatusConversationConnectorsView and
    // the lines in it), and the avatar above them.
    for (UIView* child in statusView.subviews) {
        if (![NSStringFromClass(child.class) containsString:@"ConversationConnector"]) continue;
        UIView* avatarBranch = avatar;
        while (avatarBranch.superview && avatarBranch.superview != statusView) avatarBranch = avatarBranch.superview;
        if (avatarBranch.superview == statusView) {
            NSUInteger lineIndex = [statusView.subviews indexOfObject:child];
            NSUInteger avatarIndex = [statusView.subviews indexOfObject:avatarBranch];
            if (lineIndex != NSNotFound && avatarIndex != NSNotFound && lineIndex > avatarIndex) {
                [statusView insertSubview:child belowSubview:avatarBranch];
                gTidyRaised++;
            }
        }
        for (UIView* line in child.subviews) {
            if (IsLine(line)) TrimLine(line, face, @"tweet");
        }
        if (IsLine(child)) TrimLine(child, face, @"tweet");
    }

    // The row's lines (T1StatusCell: a plain line on top, one in a rounded
    // view below), laid out before this tweet was.
    UIView* cell = statusView.superview;
    while (cell && ![cell isKindOfClass:[UITableViewCell class]]) cell = cell.superview;
    if (!cell) return;
    NSMutableArray<UIView*>* holders = [NSMutableArray arrayWithObject:cell];
    if (((UITableViewCell*)cell).contentView) [holders addObject:((UITableViewCell*)cell).contentView];
    for (UIView* holder in holders) {
        for (UIView* child in holder.subviews) {
            if (child == statusView || [statusView isDescendantOfView:child]) continue;
            if (IsLine(child)) {
                TrimLine(child, face, @"row");
                continue;
            }
            // A rounded view holding a line.
            if (CGRectGetWidth(child.frame) <= 3) {
                for (UIView* line in child.subviews) {
                    if (!IsLine(line)) continue;
                    child.clipsToBounds = YES;  // the line inside is cut with it
                    TrimLine(child, face, @"row");
                    break;
                }
            }
        }
    }
}

NSString* NFBConnectorTidyText(void) {
    return [NSString stringWithFormat:@"lines cut at an avatar: %lu | moved below the avatar: %lu\n%@",
                                      (unsigned long)gTidyTrimmed, (unsigned long)gTidyRaised,
                                      gTidySamples.count ? [gTidySamples componentsJoinedByString:@"\n"] : @"(none)"];
}

%hook T1StandardStatusView

- (void)layoutSubviews {
    %orig;
    @try {
        TidyConnectors((UIView*)self);
    } @catch (NSException* exception) {
    }
}

%end
