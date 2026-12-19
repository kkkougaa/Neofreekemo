//
//  FilterQuickHide.x
//  NeoFreeBird
//
//  7.3.224: a quick user hide in a tweet's share sheet (7.3.226: also the "…"
//  menu, as "@user 기간 뮤트하기" with 1 h / 3 h / 12 h / 24 h / 1 week / 1 month, 7.3.231: forever), so a person can be
//  put on the custom filter's user list from the timeline without opening the
//  settings. The name is added with a 24-hour time (BHTFilterRules
//  addUser:duration:) and drops off the list by itself afterwards.
//
//  The sheet is the one X builds with -[UIViewController
//  _t1_actionItemsForStatus:...] (the video download item in MediaDownloads.x
//  hooks the same method). Never for the signed-in account's own tweets, and
//  only when the author's username can be read. Hidden tweets go at the next
//  refresh. 7.3.226: shown whether or not the custom filter is on (the user
//  did not see it with the filter off); adding turns the filter on.
//
//  7.3.226: a mute-keyword button on the tweet button's long-press fan (the
//  user: "트윗버튼 꾹 눌러서 나오는 아이콘 세개 위에 하나 더"). From the X 12.48
//  dump: TFNFloatingActionButton holds a TFNExpandingButton whose items are
//  TFNExpandingButtonItem (initWithIconImageName:category:, tapAction block).
//  Our item is added to that list (accessibilityIdentifier nfb_mute_keyword)
//  whenever X sets it, only on the tweet button and only when X already has
//  sub-items there. A tap asks for a keyword and how long, and adds it to the
//  custom filter's keyword list. Setting: kemo_fab_mute_keyword.
//

#import "HookHelpers.h"
#import "Core/BHTFilterRules.h"

extern void NFBShowNotice(NSString* text);
extern TFNActionItem* NFBVideoDownloadActionItem(id status);
extern NSArray* NFBWithVideoDownloadItem(NSArray* origItems, id status);

@interface TFNExpandingButtonItem : NSObject
- (instancetype)initWithIconImageName:(NSString*)imageName category:(unsigned long long)category;
@property (nonatomic, copy) id tapAction;
@property (nonatomic, copy) NSString* imageName;
@property (nonatomic, copy) NSString* accessibilityIdentifier;
@end

@interface TFNExpandingButton : UIView
@property (nonatomic, copy) NSArray* items;
- (void)setItems:(NSArray*)items animated:(BOOL)animated;
@end

@interface TFNFloatingActionButton (NFBQuickMute)
- (TFNExpandingButton*)expandingButton;
@end

static NSString* const kMuteItemID = @"nfb_mute_keyword";
static NSString* gQHShareNote = @"share sheet never asked";
static NSString* gQHCaretNote = @"… menu never asked";
static NSString* gQHFabNote = @"tweet button never seen";
static NSString* gQHBuilderNote = @"share sheet builder never asked";
static NSString* gQHActionsNote = @"t1_actionItemsForStatus never asked";
static NSString* gQHFanNote = @"no expanding button seen";

NSString* NFBFilterQuickHideDebug(void) {
    return [NSString stringWithFormat:@"… menu: %@\n… menu (public list): %@\nshare: %@\nshare builder: %@\nfab: %@\nexpanding buttons: %@",
                                      gQHCaretNote, gQHActionsNote, gQHShareNote, gQHBuilderNote, gQHFabNote, gQHFanNote];
}

// The filter only hides once it is on, so adding from outside the settings
// turns it on (and says so).
static NSString* QHEnsureFilterOn(void) {
    if ([BHTSettings boolForKey:@"kemo_custom_filter"]) {
        return @"";
    }
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"kemo_custom_filter"];
    return [[BHTBundle sharedBundle] localizedStringForKey:@"KEMO_FILTER_TURNED_ON_SUFFIX"];
}

static id QHGetter(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) {
        return nil;
    }
    NSMethodSignature* signature = [object methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != 2 || signature.methodReturnType[0] != '@') {
        return nil;
    }
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException* exception) {
        return nil;
    }
}

static NSString* QHString(id object, NSString* name) {
    id value = QHGetter(object, name);
    return [value isKindOfClass:[NSString class]] && [value length] > 0 ? value : nil;
}

// The tweet's own author (a repost's original tweet, as the filter reads it).
static NSString* QHAuthorUsername(id status) {
    id represented = QHGetter(status, @"representedStatus") ?: status;
    id user = QHGetter(represented, @"fromUser") ?: QHGetter(represented, @"user");
    NSString* name = QHString(user, @"username") ?: QHString(user, @"screenName");
    return name ?: QHString(represented, @"fromUserScreenName");
}

static void QHPresentUserDurationSheet(NSString* username) {
    UIViewController* presenter = topMostController();
    if (!presenter || username.length == 0) {
        return;
    }
    BHTBundle* bundle = [BHTBundle sharedBundle];
    UIAlertController* sheet = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_HIDE_SHEET_TITLE"], username]
                         message:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_HIDE_SHEET_MESSAGE"]
                  preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSArray*>* choices = @[
        @[ @"KEMO_MUTE_FOR_1H", @(60 * 60) ],
        @[ @"KEMO_MUTE_FOR_3H", @(3 * 60 * 60) ],
        @[ @"KEMO_MUTE_FOR_12H", @(12 * 60 * 60) ],
        @[ @"KEMO_MUTE_FOR_24H", @(24 * 60 * 60) ],
        @[ @"KEMO_MUTE_FOR_WEEK", @(7 * 24 * 60 * 60) ],
        @[ @"KEMO_MUTE_FOR_MONTH", @(30 * 24 * 60 * 60) ],
        // 7.3.231: for good (no end time). Like every choice here it only
        // hides from timelines; notifications and mentions are not filtered.
        @[ @"KEMO_MUTE_FOR_FOREVER", @0 ],
    ];
    for (NSArray* choice in choices) {
        NSTimeInterval seconds = [choice[1] doubleValue];
        NSString* label = [bundle localizedStringForKey:choice[0]];
        [sheet addAction:[UIAlertAction actionWithTitle:label
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction* action) {
                                                    if (![BHTFilterRules addUser:username duration:seconds]) return;
                                                    NSString* done = [NSString stringWithFormat:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_HIDE_DONE"], username, label];
                                                    NFBShowNotice([done stringByAppendingString:QHEnsureFilterOn()]);
                                                }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:[bundle localizedStringForKey:@"CANCEL_ACTION_LABEL"]
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    UIPopoverPresentationController* popover = sheet.popoverPresentationController;
    if (popover) {
        popover.sourceView = presenter.view;
        popover.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1);
    }
    [presenter presentViewController:sheet animated:YES completion:nil];
}

// One item, "@user 숨기기…", put before the last item (X's cancel) of a list.
static NSArray* QHWithHideItem(NSArray* origItems, NSString* username, id account, NSString** note) {
    if (![origItems isKindOfClass:[NSArray class]] || origItems.count == 0) {
        *note = @"no items to add to";
        return origItems;
    }
    if (![origItems.firstObject isKindOfClass:objc_getClass("TFNActionItem")]) {
        *note = [NSString stringWithFormat:@"items are %@", NSStringFromClass([origItems.firstObject class])];
        return origItems;
    }
    if (username.length == 0) {
        *note = @"no username";
        return origItems;
    }
    NSString* own = QHString(account, @"username") ?: QHString(account, @"screenName");
    if (own && [own caseInsensitiveCompare:username] == NSOrderedSame) {
        *note = @"own tweet";
        return origItems;
    }
    NSString* title = [NSString stringWithFormat:[[BHTBundle sharedBundle] localizedStringForKey:@"KEMO_FILTER_QUICK_HIDE_USER"], username];
    TFNActionItem* hideItem = [%c(TFNActionItem) actionItemWithTitle:title
                                                              action:^{
                                                                  // After X's menu has gone.
                                                                  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                                                      QHPresentUserDurationSheet(username);
                                                                  });
                                                              }];
    if (!hideItem) {
        *note = @"TFNActionItem nil";
        return origItems;
    }
    for (id existing in origItems) {
        if ([existing isKindOfClass:objc_getClass("TFNActionItem")] && [((TFNActionItem*)existing).title isEqual:title]) {
            *note = [NSString stringWithFormat:@"already there for @%@", username];
            return origItems;
        }
    }
    NSMutableArray* newItems = [origItems mutableCopy];
    [newItems addObject:hideItem];
    *note = [NSString stringWithFormat:@"added for @%@ after %lu items", username, (unsigned long)origItems.count];
    return newItems;
}

%hook UIViewController
// The "…" menu's user part (follow, mute, block…): X 12.48 (dump).
- (id)_t1_userActionsForStatus:(id)status
                      fromUser:(id)fromUser
                       account:(id)account
             restrictedActions:(unsigned long long)restrictedActions
                       options:(unsigned long long)options
                        source:(id)source
                 scribeContext:(id)scribeContext {
    id origItems = %orig;
    if (![BHTSettings boolForKey:@"kemo_quick_hide_user"]) return origItems;
    NSString* username = QHString(fromUser, @"username") ?: QHString(fromUser, @"screenName") ?: QHAuthorUsername(status);
    NSString* note = nil;
    id items = QHWithHideItem(origItems, username, account, &note);
    gQHCaretNote = note;
    return items;
}

// The share sheet: 12.48 uses the shareLinkSession: form.
- (NSArray*)_t1_actionItemsForStatus:(__unsafe_unretained id)status
                             account:(__unsafe_unretained id)account
                     shareableEntity:(__unsafe_unretained id)shareableEntity
                           entityURL:(__unsafe_unretained id)entityURL
                              source:(__unsafe_unretained id)source
                             options:(NSUInteger)options
                     scribeComponent:(__unsafe_unretained id)scribeComponent
                    shareLinkSession:(__unsafe_unretained id)shareLinkSession
                           doneBlock:(__unsafe_unretained id)doneBlock {
    NSArray* origItems = NFBWithVideoDownloadItem(%orig, status);
    if (![BHTSettings boolForKey:@"kemo_quick_hide_user"] || !status) return origItems;
    NSString* note = nil;
    NSArray* items = QHWithHideItem(origItems, QHAuthorUsername(status), account, &note);
    gQHShareNote = note;
    return items;
}
%end

// 7.3.227: the "…" menu's whole list (12.48 dump: public form). The 7.3.226
// dump showed the private user-actions form never asked; whichever of the two
// X uses adds the item, once (QHWithHideItem looks for its title).
%hook UIViewController
- (id)t1_actionItemsForStatus:(id)status account:(id)account source:(id)source options:(unsigned long long)options {
    id origItems = %orig;
    if (![BHTSettings boolForKey:@"kemo_quick_hide_user"] || !status) {
        gQHActionsNote = @"asked (switch off or no tweet)";
        return origItems;
    }
    NSString* note = nil;
    id items = QHWithHideItem(origItems, QHAuthorUsername(status), account, &note);
    gQHActionsNote = note;
    return items;
}
%end

// MARK: - The share sheet (12.48)
//
// 7.3.227: X 12.48 builds its share sheet with +[T1ShareSheetBuilder
// buildShareSheetWithCustomActions:…] / buildXChatShareSheetWithAccount:…
// (12.48 dump) and the 7.3.226 dump showed the _t1_actionItemsForStatus: forms
// never asked, so the video download item and "기간 뮤트하기" were never on it.
// The items go into the first of the item lists that already holds X's own
// TFNActionItems (never into a list of something else: Swift reads it typed).

static NSString* QHClassesOf(id list) {
    if (![list isKindOfClass:[NSArray class]]) return list ? NSStringFromClass([list class]) : @"nil";
    if ([list count] == 0) return @"empty";
    return [NSString stringWithFormat:@"%lu %@", (unsigned long)[list count], NSStringFromClass([[list firstObject] class])];
}

static BOOL QHAllActionItems(id list) {
    if (![list isKindOfClass:[NSArray class]] || [list count] == 0) return NO;
    Class itemClass = objc_getClass("TFNActionItem");
    for (id item in list) {
        if (![item isKindOfClass:itemClass]) return NO;
    }
    return YES;
}

static NSArray* QHAppendOnce(NSArray* list, TFNActionItem* item) {
    if (!item) return list;
    for (TFNActionItem* existing in list) {
        if ([existing.title isEqual:item.title]) return list;
    }
    return [list arrayByAddingObject:item];
}

// Our items for this tweet into *lists[0] or the next list that can take them.
static void QHAddShareItems(NSArray* __strong* lists[], NSUInteger count, id status, id account, NSString* form) {
    NSMutableString* note = [NSMutableString stringWithFormat:@"%@:", form];
    for (NSUInteger i = 0; i < count; i++) [note appendFormat:@" [%@]", QHClassesOf(*lists[i])];
    NSUInteger target = NSNotFound;
    for (NSUInteger i = 0; i < count && target == NSNotFound; i++) {
        if (QHAllActionItems(*lists[i])) target = i;
    }
    if (!status) {
        [note appendString:@" | no tweet"];
    } else if (target == NSNotFound) {
        [note appendString:@" | no list of TFNActionItems, left alone"];
    } else {
        NSArray* list = *lists[target];
        NSUInteger before = list.count;
        list = QHAppendOnce(list, NFBVideoDownloadActionItem(status));
        BOOL video = list.count > before;
        if ([BHTSettings boolForKey:@"kemo_quick_hide_user"]) {
            NSString* hideNote = nil;
            list = QHWithHideItem(list, QHAuthorUsername(status), account, &hideNote);
            gQHShareNote = hideNote;
        }
        *lists[target] = list;
        [note appendFormat:@" | into list %lu: video %@, now %lu", (unsigned long)target, video ? @"added" : @"no", (unsigned long)list.count];
    }
    gQHBuilderNote = note;
}

%hook T1ShareSheetBuilder
+ (id)buildXChatShareSheetWithAccount:(id)account
                                 link:(id)link
                            shareable:(id)shareable
                               status:(id)status
                          actionItems:(NSArray*)actionItems
          useAlternateBackgroundColor:(BOOL)alternate
                      didDismissBlock:(id)didDismiss {
    @try {
        NSArray* __strong* lists[] = {&actionItems};
        QHAddShareItems(lists, 1, status, account, @"xchat");
    } @catch (NSException* exception) {
        gQHBuilderNote = [NSString stringWithFormat:@"xchat threw %@", exception.name];
    }
    return %orig(account, link, shareable, status, actionItems, alternate, didDismiss);
}

+ (id)buildShareSheetWithCustomActions:(NSArray*)customActions
                          inAppActions:(NSArray*)inAppActions
                    offPlatformActions:(NSArray*)offPlatformActions
                               account:(id)account
                                  link:(id)link
                             shareable:(id)shareable
                                status:(id)status
           useAlternateBackgroundColor:(BOOL)alternate
                       didDismissBlock:(id)didDismiss {
    @try {
        NSArray* __strong* lists[] = {&customActions, &inAppActions};
        QHAddShareItems(lists, 2, status, account, @"custom");
    } @catch (NSException* exception) {
        gQHBuilderNote = [NSString stringWithFormat:@"custom threw %@", exception.name];
    }
    return %orig(customActions, inAppActions, offPlatformActions, account, link, shareable, status, alternate, didDismiss);
}

+ (id)buildShareSheetWithCustomActions:(NSArray*)customActions
                          inAppActions:(NSArray*)inAppActions
                    offPlatformActions:(NSArray*)offPlatformActions
                               account:(id)account
                                  link:(id)link
                             shareable:(id)shareable
                                status:(id)status
                       previewProvider:(id)previewProvider
                           actionItems:(NSArray*)actionItems
           useAlternateBackgroundColor:(BOOL)alternate
                       didDismissBlock:(id)didDismiss {
    @try {
        NSArray* __strong* lists[] = {&customActions, &actionItems, &inAppActions};
        QHAddShareItems(lists, 3, status, account, @"custom+items");
    } @catch (NSException* exception) {
        gQHBuilderNote = [NSString stringWithFormat:@"custom+items threw %@", exception.name];
    }
    return %orig(customActions, inAppActions, offPlatformActions, account, link, shareable, status, previewProvider, actionItems,
                 alternate, didDismiss);
}
%end

// MARK: - Mute keyword on the tweet button's fan

static void QHAddKeyword(NSString* raw, NSTimeInterval seconds) {
    NSString* keyword = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (keyword.length == 0) {
        return;
    }
    [BHTFilterRules removeExpiredKeywords];
    NSArray<NSString*>* keywords = [BHTFilterRules keywords];
    NSString* existing = nil;
    for (NSString* entry in keywords) {
        if ([entry caseInsensitiveCompare:keyword] == NSOrderedSame) {
            existing = entry;
            break;
        }
    }
    if (!existing) {
        [BHTFilterRules setKeywords:[keywords arrayByAddingObject:keyword]];
        existing = keyword;
    }
    [BHTFilterRules setExpiry:seconds > 0 ? [NSDate dateWithTimeIntervalSinceNow:seconds] : nil forKeyword:existing];
    BHTBundle* bundle = [BHTBundle sharedBundle];
    NSString* format = [bundle localizedStringForKey:seconds > 0 ? @"KEMO_FILTER_QUICK_MUTE_DONE_DAY" : @"KEMO_FILTER_QUICK_MUTE_DONE"];
    NFBShowNotice([[NSString stringWithFormat:format, existing] stringByAppendingString:QHEnsureFilterOn()]);
}

static void QHPresentMuteKeywordPrompt(void) {
    UIViewController* presenter = topMostController();
    if (!presenter) {
        return;
    }
    BHTBundle* bundle = [BHTBundle sharedBundle];
    UIAlertController* alert =
        [UIAlertController alertControllerWithTitle:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_MUTE_TITLE"]
                                            message:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_MUTE_MESSAGE"]
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField* field) {
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.placeholder = [bundle localizedStringForKey:@"KEMO_FILTER_QUICK_MUTE_PLACEHOLDER"];
    }];
    __weak UIAlertController* weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_MUTE_DAY"]
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction* action) {
                                                QHAddKeyword(weakAlert.textFields.firstObject.text, 24 * 60 * 60);
                                            }]];
    [alert addAction:[UIAlertAction actionWithTitle:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_MUTE_FOREVER"]
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction* action) {
                                                QHAddKeyword(weakAlert.textFields.firstObject.text, 0);
                                            }]];
    [alert addAction:[UIAlertAction actionWithTitle:[bundle localizedStringForKey:@"CANCEL_ACTION_LABEL"]
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

static BOOL QHIsTweetButtonFan(UIView* view) {
    Class fab = objc_getClass("TFNFloatingActionButton");
    for (UIView* cursor = view.superview; cursor && fab; cursor = cursor.superview) {
        if ([cursor isKindOfClass:fab]) return YES;
    }
    return NO;
}

static BOOL QHHasMuteItem(NSArray* items) {
    for (id item in items) {
        if ([item respondsToSelector:@selector(accessibilityIdentifier)] &&
            [[item accessibilityIdentifier] isEqual:kMuteItemID]) {
            return YES;
        }
    }
    return NO;
}

static NSArray* QHWithMuteItem(UIView* button, NSArray* items) {
    if (![BHTSettings boolForKey:@"kemo_fab_mute_keyword"] || ![items isKindOfClass:[NSArray class]] || QHHasMuteItem(items)) {
        return items;
    }
    if (!QHIsTweetButtonFan(button)) {
        // 7.3.227: the 7.3.226 dump never saw the tweet button; where the fans X does make live.
        NSMutableString* chain = [NSMutableString stringWithFormat:@"%lu items in", (unsigned long)items.count];
        NSUInteger depth = 0;
        for (UIView* cursor = button.superview; cursor && depth < 4; cursor = cursor.superview, depth++) {
            [chain appendFormat:@" < %@", NSStringFromClass([cursor class])];
        }
        gQHFanNote = chain;
        return items;
    }
    if (items.count < 2) {
        gQHFabNote = [NSString stringWithFormat:@"only %lu item, left alone", (unsigned long)items.count];
        return items;
    }
    Class itemClass = objc_getClass("TFNExpandingButtonItem");
    if (!itemClass || ![itemClass instancesRespondToSelector:@selector(initWithIconImageName:category:)] ||
        ![itemClass instancesRespondToSelector:@selector(setTapAction:)]) {
        return items;
    }
    // A category X does not use, so no key command or tutorial belongs to it.
    TFNExpandingButtonItem* item = [[itemClass alloc] initWithIconImageName:@"speaker_off" category:9999];
    if (!item) {
        return items;
    }
    item.accessibilityIdentifier = kMuteItemID;
    item.accessibilityLabel = [[BHTBundle sharedBundle] localizedStringForKey:@"KEMO_FILTER_QUICK_MUTE_TITLE"];
    item.tapAction = ^{
        // After X has folded the fan away.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            QHPresentMuteKeywordPrompt();
        });
    };
    gQHFabNote = [NSString stringWithFormat:@"added after %lu of X's items", (unsigned long)items.count];
    return [items arrayByAddingObject:item];
}

%hook TFNExpandingButton
- (void)setItems:(NSArray*)items {
    %orig(QHWithMuteItem((UIView*)self, items));
}
- (void)setItems:(NSArray*)items animated:(BOOL)animated {
    %orig(QHWithMuteItem((UIView*)self, items), animated);
}
%end

%hook TFNFloatingActionButton
- (void)didMoveToWindow {
    %orig;
    if (!((UIView*)self).window || ![self respondsToSelector:@selector(expandingButton)]) return;
    TFNExpandingButton* button = [self expandingButton];
    if (![button isKindOfClass:[UIView class]] || ![button respondsToSelector:@selector(items)]) return;
    NSArray* items = button.items;
    NSArray* withOurs = QHWithMuteItem(button, items);
    if (withOurs != items) {
        [button setItems:withOurs animated:NO];
    }
}
%end

// MARK: - Mute keyword on the quick composer's tweet button (7.3.228)
//
// The user (7.3.227): "뮤트 키워드 추가도 안됨 버튼 안 생겼어". With the
// quick composer bar (X 12.48, the 7.3.226 dump) the tweet button is an
// XDSButton beside the bar, not a TFNFloatingActionButton, so the item above
// was never added. What X shows on its long press is Swift (the QuickComposer
// module is not in the dumped frameworks), so its class is not named here.
// Instead: a long press on that button is watched (never taking the touch);
// the views that appear above the button within a moment are X's icons, and
// our eye button goes above the top one, in the same window, the same size.
// It goes away with them, after a tap, or after 15 seconds. What was found is
// in the dump ("compose button").

static NSString* gQHComposeNote = @"compose button never pressed";
static __weak UIButton* gQHEyeButton;
static __weak UIView* gQHComposeButton;
static NSMutableArray<NSString*>* gQHTapLog;  // 7.3.228: taps on the tweet button (the user: "가끔 플러스 안 눌림")
static CFAbsoluteTime gQHLastAction;

static void QHTapLog(NSString* line) {
    if (!gQHTapLog) gQHTapLog = [NSMutableArray array];
    NSDateFormatter* formatter = [NSDateFormatter new];
    formatter.dateFormat = @"HH:mm:ss.SSS";
    [gQHTapLog addObject:[NSString stringWithFormat:@"%@ %@", [formatter stringFromDate:[NSDate date]], line]];
    while (gQHTapLog.count > 12) [gQHTapLog removeObjectAtIndex:0];
}

NSString* NFBFilterQuickHideComposeDebug(void) {
    NSMutableString* out = [gQHComposeNote mutableCopy];
    for (NSString* line in gQHTapLog) [out appendFormat:@"\n  %@", line];
    return out;
}

static BOOL QHIsComposeButton(UIView* button) {
    if (!button.window) return NO;
    for (UIView* cursor = button.superview; cursor; cursor = cursor.superview) {
        NSString* name = NSStringFromClass([cursor class]);
        if ([name containsString:@"TabBar"] || [name containsString:@"QuickComposer"]) return YES;
        if ([cursor isKindOfClass:[UITableViewCell class]] || [cursor isKindOfClass:[UICollectionViewCell class]]) return NO;
    }
    return NO;
}

static void QHCollectViews(UIView* view, NSMutableArray<UIView*>* out) {
    [out addObject:view];
    for (UIView* sub in view.subviews) QHCollectViews(sub, out);
}

static NSArray<UIView*>* QHAllWindowViews(void) {
    NSMutableArray<UIView*>* all = [NSMutableArray array];
    for (UIScene* scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow* window in ((UIWindowScene*)scene).windows) {
            if (!window.hidden) QHCollectViews(window, all);
        }
    }
    return all;
}

static BOOL QHVisible(UIView* view) {
    for (UIView* cursor = view; cursor; cursor = cursor.superview) {
        if (cursor.hidden || cursor.alpha < 0.05) return NO;
    }
    return view.window != nil;
}

static void QHRemoveEye(void) {
    UIButton* eye = gQHEyeButton;
    if (!eye) return;
    [UIView animateWithDuration:0.15
        animations:^{
            eye.alpha = 0;
        }
        completion:^(__unused BOOL finished) {
            [eye removeFromSuperview];
        }];
}

@interface NFBQHEyeTarget : NSObject
@end
@implementation NFBQHEyeTarget
+ (void)tapped:(UIButton*)sender {
    [sender removeFromSuperview];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        QHPresentMuteKeywordPrompt();
    });
}
@end

// X's icons: new, visible, roughly square, icon-sized views above the button.
static NSArray<UIView*>* QHFanIcons(UIView* button, NSSet<NSValue*>* before, NSMutableString* note) {
    CGRect buttonRect = [button convertRect:button.bounds toView:nil];
    NSMutableArray<UIView*>* icons = [NSMutableArray array];
    NSCountedSet* classes = [NSCountedSet set];
    for (UIView* view in QHAllWindowViews()) {
        if ([before containsObject:[NSValue valueWithNonretainedObject:view]] || view == gQHEyeButton) continue;
        if (!QHVisible(view)) continue;
        [classes addObject:NSStringFromClass([view class])];
        CGRect rect = [view convertRect:view.bounds toView:nil];
        CGFloat w = rect.size.width, h = rect.size.height;
        if (w < 28 || w > 90 || fabs(w - h) > 8) continue;
        if (CGRectGetMaxY(rect) > CGRectGetMinY(buttonRect) + 4 || CGRectGetMinY(rect) < CGRectGetMinY(buttonRect) - 420) continue;
        if (fabs(CGRectGetMidX(rect) - CGRectGetMidX(buttonRect)) > 160) continue;
        // The outermost of nested icon-sized views only.
        BOOL inside = NO;
        for (UIView* other in icons) {
            if ([view isDescendantOfView:other]) inside = YES;
        }
        if (inside) continue;
        for (NSInteger i = (NSInteger)icons.count - 1; i >= 0; i--) {
            if ([icons[(NSUInteger)i] isDescendantOfView:view]) [icons removeObjectAtIndex:(NSUInteger)i];
        }
        [icons addObject:view];
    }
    if (note) {
        NSMutableArray* names = [NSMutableArray array];
        for (NSString* name in classes) {
            if (names.count >= 8) break;
            [names addObject:[NSString stringWithFormat:@"%@ x%lu", name, (unsigned long)[classes countForObject:name]]];
        }
        [note appendFormat:@"new views: %@ | icons: %lu", names.count ? [names componentsJoinedByString:@", "] : @"none",
                           (unsigned long)icons.count];
        for (UIView* icon in icons) {
            [note appendFormat:@" [%@ %@]", NSStringFromClass([icon class]), NSStringFromCGRect([icon convertRect:icon.bounds toView:nil])];
        }
    }
    return icons;
}

static UIImage* QHSpeakerOffImage(CGFloat side) {
    static UIImage* xIcon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString* path = [[NSBundle mainBundle] pathForResource:@"TwitterSharedResources_XIconsAssets" ofType:@"bundle"];
        NSBundle* bundle = path ? [NSBundle bundleWithPath:path] : nil;
        xIcon = bundle ? [UIImage imageNamed:@"speaker_off" inBundle:bundle compatibleWithTraitCollection:nil] : nil;
    });
    if (xIcon && xIcon.size.width > 0) {
        CGFloat scale = side / MAX(xIcon.size.width, xIcon.size.height);
        CGSize size = CGSizeMake(round(xIcon.size.width * scale), round(xIcon.size.height * scale));
        UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
        UIImage* drawn = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext* context) {
            [xIcon drawInRect:CGRectMake(0, 0, size.width, size.height)];
        }];
        return [drawn imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    UIImageSymbolConfiguration* config = [UIImageSymbolConfiguration configurationWithPointSize:side * 0.85 weight:UIImageSymbolWeightSemibold];
    return [UIImage systemImageNamed:@"speaker.slash.fill" withConfiguration:config];
}

static void QHPlaceEye(NSArray<UIView*>* icons, UIView* button) {
    if (icons.count == 0 || gQHEyeButton) return;
    UIView* top = icons.firstObject;
    CGRect topRect = [top convertRect:top.bounds toView:nil];
    CGFloat gap = 12;
    if (icons.count >= 2) {
        // The fan's own spacing: the two highest icons.
        NSArray<UIView*>* sorted = [icons sortedArrayUsingComparator:^NSComparisonResult(UIView* a, UIView* b) {
            CGFloat ay = [a convertRect:a.bounds toView:nil].origin.y, by = [b convertRect:b.bounds toView:nil].origin.y;
            return ay < by ? NSOrderedAscending : (ay > by ? NSOrderedDescending : NSOrderedSame);
        }];
        top = sorted[0];
        topRect = [top convertRect:top.bounds toView:nil];
        CGRect second = [sorted[1] convertRect:sorted[1].bounds toView:nil];
        CGFloat spacing = CGRectGetMinY(second) - CGRectGetMaxY(topRect);
        if (spacing > 2 && spacing < 40) gap = spacing;
    } else {
        for (UIView* icon in icons) {
            CGRect rect = [icon convertRect:icon.bounds toView:nil];
            if (rect.origin.y < topRect.origin.y) {
                top = icon;
                topRect = rect;
            }
        }
    }
    UIWindow* window = top.window;
    if (!window) return;
    CGRect frame = CGRectMake(CGRectGetMinX(topRect), CGRectGetMinY(topRect) - gap - topRect.size.height, topRect.size.width, topRect.size.height);
    UIButton* eye = [UIButton buttonWithType:UIButtonTypeSystem];
    eye.frame = [window convertRect:frame fromView:nil];
    eye.backgroundColor = [UIColor secondarySystemBackgroundColor];
    eye.layer.cornerRadius = frame.size.width / 2;
    eye.layer.shadowColor = [UIColor blackColor].CGColor;
    eye.layer.shadowOpacity = 0.18;
    eye.layer.shadowRadius = 6;
    eye.layer.shadowOffset = CGSizeMake(0, 2);
    // 7.3.229: the user: a speaker with a line through it (X's own "speaker_off"
    // from its XIcons asset bundle, 12.48 IPA), not the eye.
    [eye setImage:QHSpeakerOffImage(frame.size.width * 0.45) forState:UIControlStateNormal];
    eye.tintColor = [UIColor labelColor];
    eye.accessibilityIdentifier = kMuteItemID;
    eye.accessibilityLabel = [[BHTBundle sharedBundle] localizedStringForKey:@"KEMO_FILTER_QUICK_MUTE_TITLE"];
    [eye addTarget:[NFBQHEyeTarget class] action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    eye.alpha = 0;
    eye.transform = CGAffineTransformMakeScale(0.6, 0.6);
    [window addSubview:eye];
    gQHEyeButton = eye;
    [UIView animateWithDuration:0.2
                     animations:^{
                         eye.alpha = 1;
                         eye.transform = CGAffineTransformIdentity;
                     }];
    // Goes with X's icons.
    NSArray<UIView*>* watched = [icons copy];
    __block NSUInteger ticks = 0;
    __block void (^check)(void);
    __weak UIButton* weakEye = eye;
    void (^body)(void) = ^{
        UIButton* still = weakEye;
        if (!still || !still.superview) {
            check = nil;
            return;
        }
        BOOL anyShown = NO;
        for (UIView* icon in watched) {
            if (QHVisible(icon)) anyShown = YES;
        }
        if (!anyShown || ++ticks > 75) {
            QHRemoveEye();
            check = nil;
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), check);
    };
    check = body;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), check);
}

@interface NFBQHComposeWatcher : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSSet<NSValue*>* before;
@end

@implementation NFBQHComposeWatcher
- (BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)other {
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer*)other {
    return NO;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer*)other {
    return NO;
}
- (void)pressed:(UILongPressGestureRecognizer*)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) return;
    if (![BHTSettings boolForKey:@"kemo_fab_mute_keyword"]) {
        gQHComposeNote = @"pressed, setting off";
        return;
    }
    UIView* button = recognizer.view;
    QHRemoveEye();
    // What is there before X's own long press (0.5 s) brings its icons.
    NSMutableSet<NSValue*>* before = [NSMutableSet set];
    for (UIView* view in QHAllWindowViews()) [before addObject:[NSValue valueWithNonretainedObject:view]];
    self.before = before;
    __weak UIView* weakButton = button;
    __weak NFBQHComposeWatcher* weakSelf = self;
    NSArray<NSNumber*>* delays = @[ @0.55, @0.8, @1.1, @1.6 ];
    for (NSNumber* delay in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView* strongButton = weakButton;
            NFBQHComposeWatcher* strongSelf = weakSelf;
            if (!strongButton || !strongSelf.before || gQHEyeButton) return;
            NSMutableString* note = [NSMutableString stringWithFormat:@"pressed, at %.2fs ", delay.doubleValue];
            NSArray<UIView*>* icons = QHFanIcons(strongButton, strongSelf.before, note);
            gQHComposeNote = note;
            if (icons.count > 0) {
                strongSelf.before = nil;
                QHPlaceEye(icons, strongButton);
            } else if (delay == delays.lastObject) {
                strongSelf.before = nil;
            }
        });
    }
}
@end

static const void* kQHWatcherKey = &kQHWatcherKey;

%hook XDSButton
- (void)didMoveToWindow {
    %orig;
    UIView* button = (UIView*)self;
    if (button.window && objc_getAssociatedObject(button, kQHWatcherKey)) gQHComposeButton = button;
    if (!button.window || objc_getAssociatedObject(button, kQHWatcherKey) || !QHIsComposeButton(button)) return;
    NFBQHComposeWatcher* watcher = [NFBQHComposeWatcher new];
    UILongPressGestureRecognizer* press = [[UILongPressGestureRecognizer alloc] initWithTarget:watcher action:@selector(pressed:)];
    press.minimumPressDuration = 0.15;
    press.cancelsTouchesInView = NO;
    press.delaysTouchesBegan = NO;
    press.delaysTouchesEnded = NO;
    press.delegate = watcher;
    [button addGestureRecognizer:press];
    objc_setAssociatedObject(button, kQHWatcherKey, watcher, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gQHComposeButton = button;
    gQHComposeNote = [NSString stringWithFormat:@"watching %@ (%@)", NSStringFromClass([button class]), button.accessibilityLabel ?: @"-"];
}
%end

// MARK: - Tweet button taps, for the dump (7.3.228)
//
// The user: the tweet button sometimes does not take a tap, while a long press
// on it works. Every touch that ends on it is written down: which view UIKit
// gave the touch to, the recognizers that saw it and their states, whether
// the button sent its action, and what is on top a moment later.

static NSString* QHStateName(UIGestureRecognizerState state) {
    switch (state) {
        case UIGestureRecognizerStatePossible: return @"possible";
        case UIGestureRecognizerStateBegan: return @"began";
        case UIGestureRecognizerStateChanged: return @"changed";
        case UIGestureRecognizerStateEnded: return @"ended";
        case UIGestureRecognizerStateCancelled: return @"cancelled";
        case UIGestureRecognizerStateFailed: return @"failed";
    }
    return @"?";
}

%hook UIWindow
- (void)sendEvent:(UIEvent*)event {
    UIView* button = gQHComposeButton;
    UITouch* touch = nil;
    if (button && event.type == UIEventTypeTouches && button.window == self) {
        UITouch* any = event.allTouches.anyObject;
        if (event.allTouches.count == 1 && any.phase == UITouchPhaseEnded &&
            CGRectContainsPoint(CGRectInset(button.bounds, -6, -6), [any locationInView:button])) {
            touch = any;
        }
    }
    if (!touch) {
        %orig;
        return;
    }
    NSTimeInterval held = touch.timestamp - [objc_getAssociatedObject(touch, &gQHTapLog) doubleValue];
    NSMutableArray* recognizers = [NSMutableArray array];
    for (UIGestureRecognizer* recognizer in touch.gestureRecognizers) {
        if (recognizers.count >= 6) break;
        [recognizers addObject:[NSString stringWithFormat:@"%@ %@%@", NSStringFromClass([recognizer class]), QHStateName(recognizer.state),
                                                          recognizer.enabled ? @"" : @" (off)"]];
    }
    UIView* receiver = touch.view;
    BOOL onButton = receiver && [receiver isDescendantOfView:button];
    NSString* control = [button isKindOfClass:[UIControl class]]
                            ? [NSString stringWithFormat:@"enabled=%d tracking=%d", ((UIControl*)button).enabled, ((UIControl*)button).tracking]
                            : @"not a UIControl";
    CFAbsoluteTime before = gQHLastAction;
    %orig;
    UIViewController* topBefore = topMostController();
    NSString* line = [NSString stringWithFormat:@"tap%@: touch went to %@%@ | %@ | %@ | recognizers: %@", held > 0 && held < 30 ? [NSString stringWithFormat:@" (%.2fs)", held] : @"",
                                                NSStringFromClass([receiver class]), onButton ? @" (the button)" : @" (NOT the button)", control,
                                                button.userInteractionEnabled ? @"interaction on" : @"interaction OFF",
                                                recognizers.count ? [recognizers componentsJoinedByString:@", "] : @"none"];
    __weak UIView* weakButton = button;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController* top = topMostController();
        QHTapLog([NSString stringWithFormat:@"%@ | action sent: %@ | on top after: %@%@", line, gQHLastAction > before ? @"yes" : @"NO",
                                            NSStringFromClass([top class]), top == topBefore ? @" (unchanged)" : @""]);
        (void)weakButton;
    });
}
%end

%hook XDSButton
- (void)sendAction:(SEL)action to:(id)target forEvent:(UIEvent*)event {
    if ((UIView*)self == gQHComposeButton) gQHLastAction = CFAbsoluteTimeGetCurrent();
    %orig;
}
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if ((UIView*)self == gQHComposeButton) {
        for (UITouch* touch in touches) objc_setAssociatedObject(touch, &gQHTapLog, @(touch.timestamp), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig;
}
%end
