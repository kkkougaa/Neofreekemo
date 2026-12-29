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

// MARK: - Compose account banner (display only)

// 7.3.181: the banner names the account the composer itself will send as, not
// the app's active account. In unified mode a reply or quote for B switches
// only the composer (UnifiedTimeline.x SwitchComposerTo: setAccount: on the
// composer, its single-tweet and table controllers and the avatar), so the
// host's currentAccount still says A while the post goes out as B. Every
// piece is read; when they do not all agree the banner says the account could
// not be confirmed instead of naming one.

static id GuardGetter(id object, NSString* name) {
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

static NSString* GuardStringProp(id object, NSString* name) {
    id value = GuardGetter(object, name);
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static void GuardCollect(UIViewController* controller, NSString* className, NSMutableArray* found) {
    if (!controller) {
        return;
    }
    if ([NSStringFromClass([controller class]) isEqualToString:className]) {
        [found addObject:controller];
    }
    for (UIViewController* child in controller.childViewControllers) {
        GuardCollect(child, className, found);
    }
}

// The one account every piece of the composer holds, or nil when one of them
// holds another (or the composer holds none). The pieces are the ones
// UnifiedTimeline.x's ComposerIsAll checks before a send.
static id ComposerAccount(UIViewController* composer) {
    id account = GuardGetter(composer, @"account");
    if (!account) {
        return nil;
    }
    NSMutableArray* singles = [NSMutableArray array];
    NSMutableArray* tables = [NSMutableArray array];
    GuardCollect(composer, @"T1TweetComposeSingleTweetViewController", singles);
    GuardCollect(composer, @"T1TweetComposeTableViewController", tables);
    for (id single in singles) {
        id held = GuardGetter(single, @"account");
        if (held && held != account) {
            return nil;
        }
        id avatar = GuardGetter(GuardGetter(single, @"avatarImageView"), @"account");
        if (avatar && avatar != account) {
            return nil;
        }
    }
    for (id table in tables) {
        id held = GuardGetter(table, @"account");
        if (held && held != account) {
            return nil;
        }
    }
    return account;
}

// "@username" for an account, probed on its user and then the account the
// way AccountBubbles.x's AccountTitle does. Empty when nothing answers.
static NSString* AccountHandle(id account) {
    id user = GuardGetter(account, @"user");
    for (id source in @[ user ?: [NSNull null], account ?: [NSNull null] ]) {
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

// "Posting as @account" for the account the composer will send as, or a
// "could not confirm the account" line when its pieces disagree or the name
// cannot be read. Never the app's active account.
NSString* ComposeAccountBannerText(UIViewController* composer) {
    NSString* handle = AccountHandle(ComposerAccount(composer));
    BHTBundle* bundle = [BHTBundle sharedBundle];
    if (handle.length == 0) {
        return [bundle localizedStringForKey:@"KEMO_COMPOSE_GUARD_UNKNOWN"];
    }
    return [NSString stringWithFormat:[bundle localizedStringForKey:@"KEMO_COMPOSE_GUARD_MESSAGE"], handle];
}

// Sets the composer's navigation prompt to the banner. Called when the
// composer appears and again after every account switch (UnifiedTimeline.x),
// so the line follows the account. Display only: no send is touched.
void ComposeAccountBannerRefresh(UIViewController* composer) {
    if (!composer || !ComposeAccountGuardEnabled()) {
        return;
    }
    NSString* banner = ComposeAccountBannerText(composer);
    if (![composer.navigationItem.prompt isEqualToString:banner]) {
        composer.navigationItem.prompt = banner;
    }
}

// 7.3.240: a plain system alert. It was FLEX's, which is no longer loaded unless
// debug mode is on.
void ShowConfirmation(void (^confirmed)(void)) {
    BHTBundle* bundle = [BHTBundle sharedBundle];
    UIAlertController* alert =
        [UIAlertController alertControllerWithTitle:nil
                                            message:[bundle localizedStringForKey:@"CONFIRM_ALERT_MESSAGE"]
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:[bundle localizedStringForKey:@"YES_ACTION_LABEL"]
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction* action) {
                                                confirmed();
                                            }]];
    [alert addAction:[UIAlertAction actionWithTitle:[bundle localizedStringForKey:@"NO_ACTION_LABEL"]
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [topMostController() presentViewController:alert animated:YES completion:nil];
}
