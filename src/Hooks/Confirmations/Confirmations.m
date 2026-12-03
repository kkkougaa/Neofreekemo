#import "Confirmations.h"

// A timeout of 0 disables undo; any positive value is the delay in seconds.
BOOL UndoTweetEnabled(void) {
    return [BHTSettings integerForKey:@"undo_tweet_timeout"] > 0;
}

BOOL FastBlockEnabled(void) {
    return [BHTSettings boolForKey:@"fast_block"];
}

void PlayCustomSendSound(void) {
    NSString* path = [[NSUserDefaults standardUserDefaults] stringForKey:@"custom_send_sound_path"];
    if (path.length == 0) {
        return;
    }

    static AVAudioPlayer* player;
    NSError* error = nil;
    player = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path]
                                                    error:&error];
    if (player && [player prepareToPlay]) {
        [player play];
    }
}

// Set while a block confirmation alert is expected, so the alert can be
// answered without being shown (Fast block/mute, below).

// MARK: - Compose account banner (display only)

// The account in use, taken the way Timeline.m and AccountBubbles.x take it:
// the shared host's currentAccount. Nothing here names an X class or method
// that those files do not already use.
static id GuardCurrentAccount(void) {
    Class hostClass = objc_getClass("T1HostViewController");
    if (!hostClass || ![hostClass respondsToSelector:@selector(sharedHostViewController)]) {
        return nil;
    }
    id host = ((id (*)(id, SEL))objc_msgSend)((id)hostClass, @selector(sharedHostViewController));
    if (![host respondsToSelector:@selector(currentAccount)]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(host, @selector(currentAccount));
}

static NSString* GuardStringProp(id object, NSString* name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) {
        return nil;
    }
    NSMethodSignature* signature = [object methodSignatureForSelector:selector];
    if (!signature || signature.methodReturnType[0] != '@') {
        return nil;
    }
    @try {
        id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
        return [value isKindOfClass:[NSString class]] ? value : nil;
    } @catch (__unused NSException* exception) {
        return nil;
    }
}

// "@username" for the account in use, probed on the account and its user the
// way AccountBubbles.x's AccountTitle does. Empty when nothing answers.
NSString* ComposeAccountTitle(void) {
    id account = GuardCurrentAccount();
    if (!account) {
        return @"";
    }
    id user = nil;
    SEL userSelector = @selector(user);
    if ([account respondsToSelector:userSelector]) {
        @try {
            user = ((id (*)(id, SEL))objc_msgSend)(account, userSelector);
        } @catch (__unused NSException* exception) {
            user = nil;
        }
    }
    for (id source in @[ user ?: [NSNull null], account ]) {
        if (source == [NSNull null]) {
            continue;
        }
        for (NSString* name in @[ @"username", @"screenName", @"displayUsername" ]) {
            NSString* value = GuardStringProp(source, name);
            if (value.length > 0) {
                return [value hasPrefix:@"@"] ? value : [@"@" stringByAppendingString:value];
            }
        }
    }
    return @"";
}

BOOL ComposeAccountGuardEnabled(void) {
    return [BHTSettings boolForKey:@"kemo_compose_account_guard"] &&
           [BHTSettings boolForKey:@"kemo_unified_exp"];
}

// The banner text shown in the composer: "Posting as @account" in the
// current language. Empty when the account's name could not be read, in
// which case the composer simply shows nothing extra. This is display
// only — nothing here intercepts or confirms a send.
NSString* ComposeAccountBannerText(void) {
    NSString* title = ComposeAccountTitle();
    if (title.length == 0) {
        return @"";
    }
    return [NSString
        stringWithFormat:[[BHTBundle sharedBundle]
                             localizedStringForKey:@"KEMO_COMPOSE_GUARD_MESSAGE"],
                         title];
}

void ShowConfirmation(void (^confirmed)(void)) {
    [(Class)objc_getClass("FLEXAlert")
        makeAlert:^(FLEXAlert* make) {
            make.message([[BHTBundle sharedBundle]
                localizedStringForKey:@"CONFIRM_ALERT_MESSAGE"]);

            make.button([[BHTBundle sharedBundle]
                            localizedStringForKey:@"YES_ACTION_LABEL"])
                .handler(^(NSArray<NSString*>* strings) {
                    confirmed();
                });

            make.button([[BHTBundle sharedBundle]
                            localizedStringForKey:@"NO_ACTION_LABEL"])
                .cancelStyle();
        }
         showFrom:topMostController()];
}
