//
//  FilterQuickHide.x
//  NeoFreeBird
//
//  7.3.224: "@user 24시간 숨기기" in a tweet's share sheet, so a person can be
//  put on the custom filter's user list from the timeline without opening the
//  settings. The name is added with a 24-hour time (BHTFilterRules
//  addTemporaryUser:duration:) and drops off the list by itself afterwards.
//
//  The sheet is the one X builds with -[UIViewController
//  _t1_actionItemsForStatus:...] (the video download item in MediaDownloads.x
//  hooks the same method). Shown only while the custom filter is on, never for
//  the signed-in account's own tweets, and only when the author's username can
//  be read. Hidden tweets go at the next refresh.
//

#import "HookHelpers.h"
#import "Core/BHTFilterRules.h"

extern void NFBShowNotice(NSString* text);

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

%hook UIViewController
- (NSArray*)_t1_actionItemsForStatus:(__unsafe_unretained id)status
                             account:(__unsafe_unretained id)account
                     shareableEntity:(__unsafe_unretained id)shareableEntity
                           entityURL:(__unsafe_unretained id)entityURL
                              source:(__unsafe_unretained id)source
                             options:(NSUInteger)options
                     scribeComponent:(__unsafe_unretained id)scribeComponent
                           doneBlock:(__unsafe_unretained id)doneBlock {
    NSArray* origItems = %orig;
    if (![BHTSettings boolForKey:@"kemo_custom_filter"] || !status) {
        return origItems;
    }
    NSString* username = QHAuthorUsername(status);
    if (username.length == 0) {
        return origItems;
    }
    NSString* own = QHString(account, @"username") ?: QHString(account, @"screenName");
    if (own && [own caseInsensitiveCompare:username] == NSOrderedSame) {
        return origItems;
    }

    BHTBundle* bundle = [BHTBundle sharedBundle];
    NSString* title = [NSString stringWithFormat:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_HIDE_USER"], username];
    NSString* done = [NSString stringWithFormat:[bundle localizedStringForKey:@"KEMO_FILTER_QUICK_HIDE_DONE"], username];
    TFNActionItem* hideItem = [%c(TFNActionItem) actionItemWithTitle:title
                                                              action:^{
                                                                  if ([BHTFilterRules addTemporaryUser:username duration:24 * 60 * 60]) {
                                                                      NFBShowNotice(done);
                                                                  }
                                                              }];
    if (!hideItem) {
        return origItems;
    }
    NSMutableArray* newItems = origItems ? [origItems mutableCopy] : [NSMutableArray array];
    NSUInteger insertIndex = newItems.count > 0 ? newItems.count - 1 : 0;
    [newItems insertObject:hideItem atIndex:insertIndex];
    return newItems;
}
%end
