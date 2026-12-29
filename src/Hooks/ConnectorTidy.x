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
#import <objc/message.h>
#import <UIKit/UIKit.h>

UIView* NFBUnifiedPlaceAvatarRing(UIView* statusView, UIView* avatar);
BOOL NFBUnifiedIsLoneModuleRow(id viewModel);

static NSUInteger gTidyTrimmed;
static NSUInteger gTidyRaised;
static NSMutableArray<NSString*>* gTidySamples;

static UIView* FindAvatar(UIView* root, Class avatarClass, NSUInteger depth) {
    if (depth > 9) return nil;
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
    // 7.3.194: B's ring sits 3 pt round the picture, so X's line (2 pt off the
    // picture) runs 1 pt into it: any overlap counts, with the gap kept.
    CGRect overlap = CGRectIntersection(CGRectInset(face, 0, -1.5), lineRect);
    if (CGRectIsNull(overlap) || CGRectGetHeight(overlap) < 0.3) return;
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

static void MatchNeighbours(UIView* cell);
static void ClearLoneLines(UIView* cell);
static void CollectRowLines(UIView* root, UIView* skip, CGRect face, NSUInteger depth, NSMutableArray* up, NSMutableArray* down);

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
        // 7.3.209: X 12.48 also draws a thread's lines in a
        // T1ConversationTreeConnectorsView ("Conversation…Tree…Connectors"),
        // which the old name test missed, so those were never cut at the avatar.
        NSString* childName = NSStringFromClass(child.class);
        if (![childName containsString:@"Conversation"] || ![childName containsString:@"Connector"]) continue;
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
    // 7.3.194: X keeps these a few views down (contentView > view > view, the
    // 7.3.192 dump), not right in the cell: found the way the dangling check
    // finds them, so they stop at B's ring too.
    NSMutableArray *rowUp = [NSMutableArray array], *rowDown = [NSMutableArray array];
    CollectRowLines(cell, statusView, face, 0, rowUp, rowDown);
    for (UIView* line in [rowUp arrayByAddingObjectsFromArray:rowDown]) {
        if (line.hidden) continue;
        if (!IsLine(line)) {
            BOOL holds = NO;
            for (UIView* inner in line.subviews) holds = holds || IsLine(inner);
            if (!holds) continue;
            line.clipsToBounds = YES;  // the line inside is cut with it
        }
        TrimLine(line, face, @"row");
    }
    ClearLoneLines(cell);
    MatchNeighbours(cell);
}

// 7.3.190 (the user's screenshot: a short line sticking out above a tweet
// whose tweet before it is not on the list). A tweet's line up is only kept
// when the row right above it is a tweet with a line down, and the other way
// round; a line we hid comes back as soon as its neighbour has one again.
// Rows that are not tweets (a "show replies" row) are never judged.
static const void* kHidByUsKey = &kHidByUsKey;
static NSUInteger gDanglingHidden;

// A line X means to show: shown, or hidden only by us.
static BOOL Intended(UIView* view) {
    return !view.hidden || objc_getAssociatedObject(view, kHidByUsKey) != nil;
}

static void CollectLines(UIView* root, CGRect face, NSUInteger depth, NSMutableArray* up, NSMutableArray* down) {
    if (depth > 9) return;
    for (UIView* child in root.subviews) {
        CGRect frame = child.frame;
        BOOL thin = CGRectGetWidth(frame) > 0 && CGRectGetWidth(frame) <= 3 && CGRectGetHeight(frame) > 4;
        if (thin && Intended(child) && child.alpha > 0.01) {
            CGRect rect = [root convertRect:frame toView:nil];
            CGFloat mid = CGRectGetMidX(rect);
            if (mid >= CGRectGetMinX(face) - 2 && mid <= CGRectGetMaxX(face) + 2) {
                if (CGRectGetMaxY(rect) <= CGRectGetMidY(face)) [up addObject:child];
                else if (CGRectGetMinY(rect) >= CGRectGetMidY(face)) [down addObject:child];
                continue;  // a line, or a rounded view holding one: not looked into
            }
        }
        if (!child.hidden) CollectLines(child, face, depth + 1, up, down);
    }
}

// The row's own lines (the tweet's are looked after above).
static void CollectRowLines(UIView* root, UIView* skip, CGRect face, NSUInteger depth, NSMutableArray* up, NSMutableArray* down) {
    if (depth > 6) return;
    for (UIView* child in root.subviews) {
        if (child == skip) continue;
        CGRect frame = child.frame;
        BOOL thin = CGRectGetWidth(frame) > 0 && CGRectGetWidth(frame) <= 3 && CGRectGetHeight(frame) > 2;
        if (thin) {
            CGRect rect = [root convertRect:frame toView:nil];
            CGFloat mid = CGRectGetMidX(rect);
            if (mid >= CGRectGetMinX(face) - 2 && mid <= CGRectGetMaxX(face) + 2) {
                if (CGRectGetMidY(rect) < CGRectGetMidY(face)) [up addObject:child];
                else [down addObject:child];
                continue;
            }
        }
        if (!child.hidden) CollectRowLines(child, skip, face, depth + 1, up, down);
    }
}

// The row's avatar (or B's ring round it) in window space; empty if none.
static CGRect FaceOf(UIView* cell) {
    static Class avatarClass;
    if (!avatarClass) avatarClass = objc_getClass("T1TappableStatusFleetLineItemView");
    UIView* avatar = avatarClass ? FindAvatar(cell, avatarClass, 0) : nil;
    if (!avatar || !avatar.superview) return CGRectNull;
    return [avatar.superview convertRect:avatar.frame toView:nil];
}

// 7.3.195: a row that has been on screen a moment (not one just reused or
// scrolled in) changes its lines with a short fade, not a blink.
static const void* kSeenAtKey = &kSeenAtKey;
static NSUInteger gLineFades;

static void FadeLineChange(UIView* line) {
    if (!line.window || UIAccessibilityIsReduceMotionEnabled()) return;
    UIView* cell = line.superview;
    while (cell && ![cell isKindOfClass:[UITableViewCell class]]) cell = cell.superview;
    NSNumber* seenAt = cell ? objc_getAssociatedObject(cell, kSeenAtKey) : nil;
    if (!seenAt || CFAbsoluteTimeGetCurrent() - seenAt.doubleValue < 0.3) return;
    CATransition* fade = [CATransition animation];
    fade.type = kCATransitionFade;
    fade.duration = 0.15;
    [line.layer addAnimation:fade forKey:@"nfbLineFade"];
    gLineFades++;
}

static void SetShown(NSArray<UIView*>* lines, BOOL shown) {
    for (UIView* line in lines) {
        BOOL ours = objc_getAssociatedObject(line, kHidByUsKey) != nil;
        if (shown) {
            if (ours) {
                FadeLineChange(line);
                line.hidden = NO;
                objc_setAssociatedObject(line, kHidByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else if (!line.hidden) {
            FadeLineChange(line);
            line.hidden = YES;
            objc_setAssociatedObject(line, kHidByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            gDanglingHidden++;
        }
    }
}

// 7.3.193: a row showing a tweet the merge took out of B's conversation and
// put in on its own (UnifiedTimeline.x). It is a tweet alone now: no lines.
static BOOL IsLoneRow(UIView* cell) {
    static Class statusViewClass;
    if (!statusViewClass) statusViewClass = objc_getClass("T1StandardStatusView");
    if (!statusViewClass) return NO;
    NSMutableArray<UIView*>* queue = [NSMutableArray arrayWithObject:cell];
    for (NSUInteger i = 0; i < queue.count && i < 64; i++) {
        UIView* view = queue[i];
        if ([view isKindOfClass:statusViewClass]) {
            if (![view respondsToSelector:@selector(viewModel)]) return NO;
            id model = ((id (*)(id, SEL))objc_msgSend)(view, @selector(viewModel));
            return NFBUnifiedIsLoneModuleRow(model);
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return NO;
}

static NSUInteger gLoneCleared;

// 7.3.209 (the user: unrelated tweets stuck together with no line between
// them). A tweet taken out of B's conversation keeps X's idea that it is part
// of that conversation, so X leaves out the hairline at the top of its row and
// it looks joined to the unrelated row above. Such a row gets a hairline of
// its own, coloured like X's on a neighbouring row.
static const void* kLoneSeparatorKey = &kLoneSeparatorKey;
static NSUInteger gLoneSeparators;

// X's hairline at the top of a row: a flat layer at y 0 across most of it.
static CALayer* TopHairline(CALayer* layer, CALayer* root, CGFloat width, int depth, CALayer* skip) {
    if (depth > 8 || layer.hidden || layer.opacity < 0.05 || layer == skip) return nil;
    if (depth > 0) {
        CGRect frame = [layer.superlayer convertRect:layer.frame toLayer:root];
        if (CGRectGetHeight(frame) > 0 && CGRectGetHeight(frame) <= 1.5 && CGRectGetWidth(frame) > width * 0.6 &&
            CGRectGetMinY(frame) < 1 && layer.backgroundColor) {
            return layer;
        }
    }
    for (CALayer* sub in layer.sublayers) {
        CALayer* found = TopHairline(sub, root, width, depth + 1, skip);
        if (found) return found;
    }
    return nil;
}

static void HideLoneSeparator(UITableViewCell* cell) {
    CALayer* ours = objc_getAssociatedObject(cell, kLoneSeparatorKey);
    if (!ours || ours.hidden) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ours.hidden = YES;
    [CATransaction commit];
}

static void PlaceLoneSeparator(UITableViewCell* cell, BOOL lone) {
    CALayer* ours = objc_getAssociatedObject(cell, kLoneSeparatorKey);
    if (!lone) {
        HideLoneSeparator(cell);
        return;
    }
    CGFloat width = CGRectGetWidth(cell.bounds);
    if (width <= 0) return;
    if (TopHairline(cell.layer, cell.layer, width, 0, ours)) {
        HideLoneSeparator(cell);  // X drew its own
        return;
    }
    UIColor* color = nil;  // an object, so the CGColor in it stays alive until it is used
    UIView* table = cell.superview;
    while (table && ![table isKindOfClass:[UITableView class]]) table = table.superview;
    for (UITableViewCell* other in ((UITableView*)table).visibleCells) {
        if (other == cell) continue;
        CALayer* theirs = TopHairline(other.layer, other.layer, width, 0, objc_getAssociatedObject(other, kLoneSeparatorKey));
        if (theirs) {
            CGColorRef drawn = theirs.backgroundColor;
            color = drawn ? [UIColor colorWithCGColor:drawn] : nil;
            break;
        }
    }
    if (!color) color = [UIColor.separatorColor resolvedColorWithTraitCollection:cell.traitCollection];
    if (!ours) {
        ours = [CALayer layer];
        ours.name = @"nfbLoneSeparator";
        ours.zPosition = 100;
        objc_setAssociatedObject(cell, kLoneSeparatorKey, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        gLoneSeparators++;
    }
    if (ours.superlayer != cell.layer) [cell.layer addSublayer:ours];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat scale = cell.window.screen.scale ?: UIScreen.mainScreen.scale;
    ours.frame = CGRectMake(0, 0, width, 1.0 / MAX(scale, 1.0));
    ours.backgroundColor = color.CGColor;
    ours.hidden = NO;
    [CATransaction commit];
}

static void ClearLoneLines(UIView* cell) {
    CGRect face = FaceOf(cell);
    if (CGRectIsNull(face)) return;
    NSMutableArray *up = [NSMutableArray array], *down = [NSMutableArray array];
    CollectLines(cell, face, 0, up, down);
    BOOL lone = IsLoneRow(cell);
    // Only put on here; the neighbour check below takes it off again.
    if (lone && [cell isKindOfClass:[UITableViewCell class]]) PlaceLoneSeparator((UITableViewCell*)cell, YES);
    if (lone) {
        NSUInteger before = gDanglingHidden;
        SetShown(up, NO);
        SetShown(down, NO);
        if (gDanglingHidden > before) {
            gLoneCleared += gDanglingHidden - before;
            NoteSample(@"B's conversation tweet shown alone: its lines taken off");
        }
    } else {
        // A reused row: lines we took off another tweet come back; the
        // neighbours below decide again.
        SetShown(up, YES);
        SetShown(down, YES);
    }
}

static void MatchNeighbour(UIView* upper, UIView* lower) {
    CGRect upperFace = FaceOf(upper), lowerFace = FaceOf(lower);
    if (CGRectIsNull(upperFace) || CGRectIsNull(lowerFace)) return;  // not two tweets
    NSMutableArray *upperUp = [NSMutableArray array], *upperDown = [NSMutableArray array];
    NSMutableArray *lowerUp = [NSMutableArray array], *lowerDown = [NSMutableArray array];
    CollectLines(upper, upperFace, 0, upperUp, upperDown);
    CollectLines(lower, lowerFace, 0, lowerUp, lowerDown);
    BOOL joined = upperDown.count > 0 && lowerUp.count > 0 && !IsLoneRow(upper) && !IsLoneRow(lower);
    if (!joined && (upperDown.count || lowerUp.count)) {
        NoteSample([NSString stringWithFormat:@"dangling: down %lu above, up %lu below -> hidden",
                                              (unsigned long)upperDown.count, (unsigned long)lowerUp.count]);
    }
    SetShown(upperDown, joined);
    SetShown(lowerUp, joined);
    // 7.3.209: a tweet whose line up has nothing to meet is not part of the
    // row above, so it is kept apart by a hairline as a tweet of its own is.
    if ([lower isKindOfClass:[UITableViewCell class]]) {
        PlaceLoneSeparator((UITableViewCell*)lower, IsLoneRow(lower) || (!joined && lowerUp.count > 0));
    }
}

static void MatchNeighbours(UIView* cell) {
    UIView* table = cell.superview;
    while (table && ![table isKindOfClass:[UITableView class]]) table = table.superview;
    if (!table) return;
    CGRect mine = [cell.superview convertRect:cell.frame toView:table];
    for (UITableViewCell* other in ((UITableView*)table).visibleCells) {
        if (other == cell || other.hidden) continue;
        CGRect theirs = [other.superview convertRect:other.frame toView:table];
        if (fabs(CGRectGetMaxY(theirs) - CGRectGetMinY(mine)) < 1.5) MatchNeighbour(other, cell);
        else if (fabs(CGRectGetMinY(theirs) - CGRectGetMaxY(mine)) < 1.5) MatchNeighbour(cell, other);
    }
}

// 7.3.194 (the user: a tweet opened with "더보기" sometimes runs over the
// next one). The row's height is X's cached size for the item; when the tweet
// inside grows (a long post opened in place) and the size is not asked again,
// the tweet's buttons end below the row's bottom. After a row is laid out, a
// row whose buttons end below it asks X to size that row again
// (-[TFNDataViewController updateCellSizesForItemsAtIndexPaths:], 12.48 dump).
static const void* kFitPendingKey = &kFitPendingKey;
static const void* kFitTriesKey = &kFitTriesKey;
static NSUInteger gFitAsked, gFitGaveUp, gFitAnimated;
static NSString* gFitLast = @"-";

static UIView* ActionsRow(UIView* statusView) {
    for (UIView* child in statusView.subviews) {
        if (child.hidden || child.alpha < 0.01) continue;
        if ([NSStringFromClass(child.class) hasPrefix:@"TTAStatusInlineActionsView"]) return child;
    }
    return nil;
}

static void CheckFit(UITableViewCell* cell) {
    if (!cell.window || cell.hidden) return;
    if (![cell respondsToSelector:@selector(statusView)]) return;
    UIView* status = ((id (*)(id, SEL))objc_msgSend)(cell, @selector(statusView));
    if (![status isKindOfClass:[UIView class]] || status.hidden) return;
    UIView* actions = ActionsRow(status);
    if (!actions || !actions.superview) return;
    CGFloat bottom = CGRectGetMaxY([actions.superview convertRect:actions.frame toView:cell]);
    CGFloat height = CGRectGetHeight(cell.bounds);
    NSInteger tries = [objc_getAssociatedObject(cell, kFitTriesKey) integerValue];
    if (bottom <= height + 1) {
        if (tries) objc_setAssociatedObject(cell, kFitTriesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (tries >= 2) {  // X keeps the size: leave it, never loop
        if (tries == 2) {
            gFitGaveUp++;
            objc_setAssociatedObject(cell, kFitTriesKey, @3, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    objc_setAssociatedObject(cell, kFitTriesKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView* table = cell.superview;
    while (table && ![table isKindOfClass:[UITableView class]]) table = table.superview;
    if (!table) return;
    NSIndexPath* path = [(UITableView*)table indexPathForCell:cell];
    if (!path) return;
    static Class dataControllerClass;
    if (!dataControllerClass) dataControllerClass = objc_getClass("TFNDataViewController");
    id controller = nil;
    for (UIResponder* r = table.nextResponder; r; r = r.nextResponder) {
        if (dataControllerClass && [r isKindOfClass:dataControllerClass]) {
            controller = r;
            break;
        }
    }
    SEL update = NSSelectorFromString(@"updateCellSizesForItemsAtIndexPaths:");
    gFitAsked++;
    gFitLast = [NSString stringWithFormat:@"%@ row %ld.%ld: buttons end at %.0f, row %.0f high -> %@",
                                          [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                                         dateStyle:NSDateFormatterNoStyle
                                                                         timeStyle:NSDateFormatterMediumStyle],
                                          (long)path.section, (long)path.row, bottom, height,
                                          [controller respondsToSelector:update] ? @"X sized it again" : @"table updated"];
    // 7.3.195 (the user: grow smoothly): the first time X's animated size
    // update (-[TFNDataViewController performAnimatedCellSizeUpdates:
    // forItemAtIndexPath:keepingItemTopVisible:], 12.48 dump), keeping the
    // tweet's top where it is; if the row is still short after that, the plain one.
    SEL animated = NSSelectorFromString(@"performAnimatedCellSizeUpdates:forItemAtIndexPath:keepingItemTopVisible:");
    BOOL done = NO;
    if (tries == 0 && [controller respondsToSelector:animated] && !UIAccessibilityIsReduceMotionEnabled()) {
        void (^nothing)(void) = ^{
        };
        done = ((BOOL (*)(id, SEL, id, id, BOOL))objc_msgSend)(controller, animated, nothing, path, YES);
        if (done) gFitAnimated++;
    }
    if (done) {
    } else if ([controller respondsToSelector:update]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, update, @[ path ]);
    } else {
        [(UITableView*)table beginUpdates];
        [(UITableView*)table endUpdates];
    }
}

%hook T1StatusCell

- (void)layoutSubviews {
    %orig;
    UITableViewCell* cell = (UITableViewCell*)self;
    if (cell.window && !objc_getAssociatedObject(cell, kSeenAtKey)) {
        objc_setAssociatedObject(cell, kSeenAtKey, @(CFAbsoluteTimeGetCurrent()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (objc_getAssociatedObject(cell, kFitPendingKey)) return;
    objc_setAssociatedObject(cell, kFitPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UITableViewCell* weakCell = cell;
    dispatch_async(dispatch_get_main_queue(), ^{
        UITableViewCell* strongCell = weakCell;
        if (!strongCell) return;
        objc_setAssociatedObject(strongCell, kFitPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        @try {
            CheckFit(strongCell);
        } @catch (NSException* exception) {
        }
    });
}

- (void)prepareForReuse {
    %orig;
    objc_setAssociatedObject(self, kFitTriesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, kSeenAtKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    HideLoneSeparator((UITableViewCell*)self);
}

%end

NSString* NFBConnectorTidyText(void) {
    return [NSString stringWithFormat:@"row too short for its tweet (\"더보기\"): sized again %lu (animated %lu), lines faded %lu, X kept the size %lu | last: %@\n"
                                      @"lines cut at an avatar: %lu | moved below the avatar: %lu | dangling hidden: %lu (of B's tweets shown alone %lu) | hairlines added to B's lone rows: %lu\n%@",
                                      (unsigned long)gFitAsked, (unsigned long)gFitAnimated, (unsigned long)gLineFades, (unsigned long)gFitGaveUp, gFitLast,
                                      (unsigned long)gTidyTrimmed, (unsigned long)gTidyRaised, (unsigned long)gDanglingHidden, (unsigned long)gLoneCleared, (unsigned long)gLoneSeparators,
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
