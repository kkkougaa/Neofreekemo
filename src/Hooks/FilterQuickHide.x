//
//  FilterQuickHide.x
//  NeoFreeBird
//
//  7.3.224: a quick user hide in a tweet's share sheet (7.3.226: also the "…"
//  menu, as "@user 기간 뮤트하기" with 1 h / 3 h / 12 h / 24 h / 1 week / 1 month), so a person can be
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

NSString* NFBFilterQuickHideDebug(void) {
    return [NSString stringWithFormat:@"… menu: %@\nshare: %@\nfab: %@", gQHCaretNote, gQHShareNote, gQHFabNote];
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
    NSArray* origItems = %orig;
    if (![BHTSettings boolForKey:@"kemo_quick_hide_user"] || !status) return origItems;
    NSString* note = nil;
    NSArray* items = QHWithHideItem(origItems, QHAuthorUsername(status), account, &note);
    gQHShareNote = note;
    return items;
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
    if (![BHTSettings boolForKey:@"kemo_fab_mute_keyword"] || ![items isKindOfClass:[NSArray class]] ||
        QHHasMuteItem(items) || !QHIsTweetButtonFan(button)) {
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
    TFNExpandingButtonItem* item = [[itemClass alloc] initWithIconImageName:@"eye_off" category:9999];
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
