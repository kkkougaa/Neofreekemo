#import "Profile.h"

// MARK: - Copy profile info

%hook T1ProfileHeaderViewController

- (id)profileMoreActionsBaseActionItemsWithSender:(id)sender {
    NSArray* items = %orig;

    if (![BHTSettings boolForKey:@"copy_profile_info"] ||
        ![items isKindOfClass:[NSArray class]]) {
        return items;
    }

    if (![items.firstObject isKindOfClass:%c(TFNActionItem)]) {
        return items;
    }

    T1ProfileUserViewModel* viewModel = self.viewModel;
    if (![viewModel respondsToSelector:@selector(username)]) {
        return items;
    }

    TFNActionItem* copyItem = [%c(TFNActionItem)
        actionItemWithTitle:[[BHTBundle sharedBundle]
                                localizedStringForKey:@"COPY_PROFILE_INFO_TITLE"]
                  imageName:@"copy_stroke"
                     action:^{
                         dispatch_async(dispatch_get_main_queue(), ^{
                             PresentCopyProfileInfoSheet(viewModel);
                         });
                     }];

    return copyItem ? [items arrayByAddingObject:copyItem] : items;
}

%end

// MARK: - Hide premium offer

%hook T1ProfileSummaryView

- (BOOL)shouldShowGetVerifiedButton {
    return [BHTSettings boolForKey:@"hide_premium_offer"] ? NO : %orig;
}

%end

// MARK: - Show unrounded follower/following counts

%hook T1ProfileFriendsFollowingViewModel

- (id)_t1_followCountTextWithLabel:(__unsafe_unretained id)label
                     singularLabel:(__unsafe_unretained id)singularLabel
                             count:(NSNumber*)count
                       highlighted:(BOOL)highlighted {
    id original = %orig;
    if (![BHTSettings boolForKey:@"show_unrounded_counts"]) {
        return original;
    }

    if (![count isKindOfClass:[NSNumber class]] ||
        ![original isKindOfClass:[NSAttributedString class]]) {
        return original;
    }

    NSString* abbreviated = [count tfs_twitterAbbreviated];
    NSNumberFormatter* formatter = [[NSNumberFormatter alloc] init];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    NSString* fullCount = [formatter stringFromNumber:count];

    if (!abbreviated.length || !fullCount.length || [abbreviated isEqualToString:fullCount]) {
        return original;
    }

    NSRange range = [[original string] rangeOfString:abbreviated];
    if (range.location == NSNotFound) {
        return original;
    }

    NSMutableAttributedString* expanded = [original mutableCopy];
    [expanded replaceCharactersInRange:range withString:fullCount];
    return [expanded copy];
}

%end

// MARK: - Show unrounded tweet/post count

%hook T1ProfileDisplayNormalMainContentProvider

- (id)_tweetsSubtitle {
    id original = %orig;

    if (![BHTSettings boolForKey:@"show_unrounded_counts"]) {
        return original;
    }

    NSNumber* count = self.viewModel.tweetCount;
    if (![count isKindOfClass:[NSNumber class]] || ![original isKindOfClass:[NSString class]]) {
        return original;
    }

    NSString* abbreviated = [count tfs_twitterAbbreviated];
    NSNumberFormatter* formatter = [[NSNumberFormatter alloc] init];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    NSString* fullCount = [formatter stringFromNumber:count];

    if (!abbreviated.length || !fullCount.length || [abbreviated isEqualToString:fullCount]) {
        return original;
    }

    NSRange range = [(NSString*)original rangeOfString:abbreviated];
    if (range.location == NSNotFound) {
        return original;
    }

    return [(NSString*)original stringByReplacingCharactersInRange:range withString:fullCount];
}

%end

// MARK: - "전체" as the profile's first tab
//
// 7.3.204: a profile opened on "게시물" (posts only); it opens on "전체"
// now. Read from the 12.48 T1Twitter binary:
// - -[T1ProfileDisplayNormalMainContentProvider contentMainEntries] puts
//   allPostsEntry (USER_PROFILE_ALL_TAB_LABEL, "전체") and tweetsOnlyEntry
//   (USER_TWEETS_COUNT_LABEL, "게시물") in the first tab group.
// - -[T1ProfileViewController _t1_landingEntryForProvider:] (@24@0:8@16) picks
//   the tab a profile opens on: the videos or articles tab when that was kept,
//   otherwise tweetsOnlyEntry. -_updateDisplayForCurrentState selects it.
// Only that default is changed; a kept videos/articles tab stays as X has it.

%hook T1ProfileViewController

- (id)_t1_landingEntryForProvider:(id)provider {
    id entry = %orig;
    @try {
        SEL tweetsOnly = NSSelectorFromString(@"tweetsOnlyEntry");
        SEL allPosts = NSSelectorFromString(@"allPostsEntry");
        if (!entry || ![provider respondsToSelector:tweetsOnly] || ![provider respondsToSelector:allPosts]) return entry;
        if (entry != ((id (*)(id, SEL))objc_msgSend)(provider, tweetsOnly)) return entry;
        id all = ((id (*)(id, SEL))objc_msgSend)(provider, allPosts);
        // Only when "전체" is really one of the provider's tabs.
        NSArray* groups = [provider respondsToSelector:NSSelectorFromString(@"contentMainEntries")]
                              ? ((id (*)(id, SEL))objc_msgSend)(provider, NSSelectorFromString(@"contentMainEntries"))
                              : nil;
        if (!all || ![groups isKindOfClass:[NSArray class]]) return entry;
        for (id group in groups) {
            if ([group isKindOfClass:[NSArray class]] && [(NSArray*)group containsObject:all]) return all;
        }
    } @catch (NSException* exception) {
        NSLog(@"[BHT] profile all tab: %@", exception.name);
    }
    return entry;
}

%end
