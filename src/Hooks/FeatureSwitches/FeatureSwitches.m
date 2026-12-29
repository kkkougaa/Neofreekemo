#import <os/lock.h>
#import "FeatureSwitches.h"
#import "FeatureSwitchRules.h"

@interface BHTFeatureSwitchRule ()
@property (nonatomic, copy, readwrite) NSSet<NSString*>* keys;
@property (nonatomic, copy, readwrite) NSString* prefix;
@property (nonatomic, copy, readwrite) NSString* suffix;
@property (nonatomic, copy, readwrite) NSString* setting;
@property (nonatomic, strong, readwrite) id enabledValue;
@property (nonatomic, strong, readwrite) id disabledValue;
@property (nonatomic, readwrite) BHTFeatureSwitchPolicy policy;
@end

__thread BOOL DashPanelIDQuery = NO;
__thread BOOL ReportGenuineSubscription = NO;
__thread BOOL ReportGenuineTabGates = NO;
static char SensitiveMediaRevealPendingKey;
static char SensitiveMediaButtonHiddenKey;

@implementation BHTFeatureSwitchRule
@end

static BOOL AccountIsGenuinelyPremium(void) {
    Class hostClass = objc_getClass("T1HostViewController");
    id host = ((id (*)(id, SEL))objc_msgSend)(
        (id)hostClass, @selector(sharedHostViewController));
    id account = ((id (*)(id, SEL))objc_msgSend)(host, @selector(currentAccount));
    if (![account respondsToSelector:@selector(isPremiumTierUser)]) {
        return NO;
    }

    BOOL saved = ReportGenuineSubscription;
    ReportGenuineSubscription = YES;
    BOOL premium =
        ((BOOL (*)(id, SEL))objc_msgSend)(account, @selector(isPremiumTierUser));
    ReportGenuineSubscription = saved;
    return premium;
}

static id accountFeatureSwitches(void) {
    Class switchesClass = objc_getClass("TFSAccountFeatureSwitches");
    if (![(id)switchesClass
            respondsToSelector:@selector(lastUsedAccountFeatureSwitches)]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(
        (id)switchesClass, @selector(lastUsedAccountFeatureSwitches));
}

static BOOL genuineTabGateFlag(id receiver, SEL selector) {
    if (![receiver respondsToSelector:selector]) {
        return NO;
    }

    BOOL saved = ReportGenuineTabGates;
    ReportGenuineTabGates = YES;
    BOOL value = ((BOOL (*)(id, SEL))objc_msgSend)(receiver, selector);
    ReportGenuineTabGates = saved;
    return value;
}

static id featureSwitchesProvider(void) {
    id accountSwitches = accountFeatureSwitches();
    if (![accountSwitches respondsToSelector:@selector(provider)]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(accountSwitches, @selector(provider));
}

static BOOL genuineSwitchBool(NSString* key) {
    id provider = featureSwitchesProvider();
    if (![provider respondsToSelector:@selector(boolForKey:)]) {
        return NO;
    }

    BOOL saved = ReportGenuineTabGates;
    ReportGenuineTabGates = YES;
    BOOL value = ((BOOL (*)(id, SEL, NSString*))objc_msgSend)(
        provider, @selector(boolForKey:), key);
    ReportGenuineTabGates = saved;
    return value;
}

static BOOL RuleMatchesKey(BHTFeatureSwitchRule* rule, NSString* key) {
    if ([rule.keys containsObject:key]) {
        return YES;
    }
    return rule.prefix && [key hasPrefix:rule.prefix] &&
           (!rule.suffix || [key hasSuffix:rule.suffix]);
}

// The first rule for a key, or nil. The rules never change while the app runs and
// matching looks at the key alone, so the answer is kept; X asks for the same few
// hundred keys over and over, from any thread. Only the rule is kept, never its
// value: settings are still read on every lookup.
static BHTFeatureSwitchRule* RuleForKey(NSString* key) {
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static NSMutableDictionary<NSString*, id>* known;

    os_unfair_lock_lock(&lock);
    id kept = known[key];
    os_unfair_lock_unlock(&lock);
    if (kept) {
        return kept == (id)NSNull.null ? nil : kept;
    }

    BHTFeatureSwitchRule* found = nil;
    for (BHTFeatureSwitchRule* rule in BHTFeatureSwitchRules()) {
        if (RuleMatchesKey(rule, key)) {
            found = rule;
            break;
        }
    }

    os_unfair_lock_lock(&lock);
    if (!known) known = [NSMutableDictionary dictionary];
    known[key] = found ?: (id)NSNull.null;
    os_unfair_lock_unlock(&lock);
    return found;
}

// X's own Show/Hide button, or nil until the overlay has created and attached it.
static UIButton* BHTSensitiveMediaRevealButton(HFSensitiveTweetBlurredInterstitialView* overlay) {
    UIButton* button = objectIvar(overlay, "$__lazy_storage_$_showOrHideMediaButton");
    if (![button isKindOfClass:UIButton.class] || ![button isDescendantOfView:overlay]) {
        return nil;
    }
    return button;
}

void BHTUpdateSensitiveMediaRevealButton(HFSensitiveTweetBlurredInterstitialView* overlay) {
    UIButton* button = BHTSensitiveMediaRevealButton(overlay);
    if (!button) {
        return;
    }

    BOOL shouldHide = [BHTSettings boolForKey:@"disable_sensitive_tweet_warnings"] &&
                      [overlay respondsToSelector:@selector(blurViewIsHidden)] &&
                      overlay.blurViewIsHidden;
    if (shouldHide && !button.hidden) {
        objc_setAssociatedObject(button, &SensitiveMediaButtonHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        button.hidden = YES;
    } else if (!shouldHide && objc_getAssociatedObject(button, &SensitiveMediaButtonHiddenKey)) {
        objc_setAssociatedObject(button, &SensitiveMediaButtonHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        button.hidden = NO;
    }
}

static void BHTRevealSensitiveMedia(HFSensitiveTweetBlurredInterstitialView* overlay) {
    if (!overlay.window || overlay.hidden ||
        ![BHTSettings boolForKey:@"disable_sensitive_tweet_warnings"] ||
        ![overlay respondsToSelector:@selector(blurViewIsHidden)] || overlay.blurViewIsHidden ||
        ![overlay respondsToSelector:@selector(delegate)] ||
        ![overlay respondsToSelector:@selector(showOrHideMediaButtonPressed:)]) {
        return;
    }

    id<BHTSensitiveMediaOverlayDelegate> delegate = overlay.delegate;
    if (![delegate respondsToSelector:@selector(blurViewRequiresAgeVerificationToRevealWithBlurView:)] ||
        [delegate blurViewRequiresAgeVerificationToRevealWithBlurView:overlay]) {
        return;
    }

    // Use the native Show action
    UIButton* button = BHTSensitiveMediaRevealButton(overlay);
    if (!button) {
        return;
    }
    [overlay showOrHideMediaButtonPressed:button];
    BHTUpdateSensitiveMediaRevealButton(overlay);
}

void BHTScheduleSensitiveMediaReveal(HFSensitiveTweetBlurredInterstitialView* overlay) {
    if (!overlay.window || ![BHTSettings boolForKey:@"disable_sensitive_tweet_warnings"] ||
        objc_getAssociatedObject(overlay, &SensitiveMediaRevealPendingKey)) {
        return;
    }

    objc_setAssociatedObject(overlay, &SensitiveMediaRevealPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Let X finish configuring the view and its delegate before revealing the media.
    __weak HFSensitiveTweetBlurredInterstitialView* weakOverlay = overlay;
    dispatch_async(dispatch_get_main_queue(), ^{
        HFSensitiveTweetBlurredInterstitialView* attachedOverlay = weakOverlay;
        if (attachedOverlay) {
            BHTRevealSensitiveMedia(attachedOverlay);
            objc_setAssociatedObject(attachedOverlay, &SensitiveMediaRevealPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    });
}

#pragma mark - Rule descriptions

BHTFeatureSwitchRule* BHTSettingSwitches(NSArray<NSString*>* keys, NSString* setting,
                                         NSNumber* enabledValue, NSNumber* disabledValue) {
    BHTFeatureSwitchRule* rule = [BHTFeatureSwitchRule new];
    rule.keys = [NSSet setWithArray:keys];
    rule.setting = setting;
    rule.enabledValue = enabledValue;
    rule.disabledValue = disabledValue;
    return rule;
}

BHTFeatureSwitchRule* BHTFixedSwitches(NSArray<NSString*>* keys, NSNumber* value) {
    return BHTSettingSwitches(keys, nil, value, nil);
}

BHTFeatureSwitchRule* BHTPatternSwitches(NSString* prefix, NSString* suffix, NSString* setting,
                                         NSNumber* enabledValue, NSNumber* disabledValue) {
    BHTFeatureSwitchRule* rule = BHTSettingSwitches(@[], setting, enabledValue, disabledValue);
    rule.prefix = prefix;
    rule.suffix = suffix;
    return rule;
}

BHTFeatureSwitchRule* BHTTabGateSwitches(NSArray<NSString*>* keys) {
    BHTFeatureSwitchRule* rule = BHTFixedSwitches(keys, @YES);
    rule.policy = BHTFeatureSwitchPolicyTabGate;
    return rule;
}

BHTFeatureSwitchRule* BHTBrandedSwitches(NSArray<NSString*>* keys, NSNumber* twitterValue,
                                         NSNumber* otherValue) {
    BHTFeatureSwitchRule* rule = BHTSettingSwitches(keys, nil, twitterValue, otherValue);
    rule.policy = BHTFeatureSwitchPolicyBranding;
    return rule;
}

BHTFeatureSwitchRule* BHTPremiumSwitches(NSArray<NSString*>* keys) {
    BHTFeatureSwitchRule* rule = BHTFixedSwitches(keys, @NO);
    rule.policy = BHTFeatureSwitchPolicyPremium;
    return rule;
}

BHTFeatureSwitchRule* BHTVerticalBarSwitches(NSArray<NSString*>* keys, id value) {
    BHTFeatureSwitchRule* rule = BHTFixedSwitches(keys, value);
    rule.policy = BHTFeatureSwitchPolicyVerticalBar;
    return rule;
}

static BOOL BHTVerticalTabRailActive(void) {
    return [BHTSettings boolForKey:@"vertical_tab_rail"] && NFBLiquidGlassEnabled() &&
           [BHTManager deviceHasVerticalBar];
}

#pragma mark - Evaluation

id BHTFeatureSwitchOverrideValue(NSString* key, BOOL reportGenuineTabGates,
                                 BOOL (^isGenuinelyPremium)(void)) {
    if (![key isKindOfClass:NSString.class]) {
        return nil;
    }

    BHTFeatureSwitchRule* rule = RuleForKey(key);
    if (!rule) {
        return nil;
    }
    switch (rule.policy) {
        case BHTFeatureSwitchPolicyTabGate:
            return reportGenuineTabGates ? nil : rule.enabledValue;
        case BHTFeatureSwitchPolicyBranding:
            return [BHTManager isTwitterBranded] ? rule.enabledValue : rule.disabledValue;
        case BHTFeatureSwitchPolicyPremium:
            return isGenuinelyPremium() ? nil : rule.enabledValue;
        case BHTFeatureSwitchPolicyVerticalBar:
            return BHTVerticalTabRailActive() ? rule.enabledValue : nil;
        case BHTFeatureSwitchPolicySetting:
            return !rule.setting || [BHTSettings boolForKey:rule.setting]
                       ? rule.enabledValue
                       : rule.disabledValue;
    }
    return nil;
}

static NSInteger gPullAnimationAsked = 0;

// For the shake dump: was X's pull to refresh animation asked about at all?
NSString* NFBPullAnimationDebugText(void) {
    return [NSString stringWithFormat:@"plainRefresh=%d pullAnimationAsked=%ld",
                                      [BHTSettings boolForKey:@"kemo_plain_refresh"], (long)gPullAnimationAsked];
}

// For the shake dump: which undo refresh switches X asked about, how often,
// and what it was told (nil = X's own value).
static NSMutableDictionary<NSString*, NSString*>* gUndoAsked;

static void NFBNoteUndoAsk(NSString* key, id value) {
    @synchronized([NSObject class]) {
        if (!gUndoAsked) gUndoAsked = [NSMutableDictionary dictionary];
        NSInteger count = [[gUndoAsked[key] componentsSeparatedByString:@"x"].firstObject integerValue] + 1;
        gUndoAsked[key] = [NSString stringWithFormat:@"%ldx=%@", (long)count, value ?: @"orig"];
    }
}

NSString* NFBUndoSwitchDebugText(void) {
    @synchronized([NSObject class]) {
        return gUndoAsked.count ? gUndoAsked.description : @"(X never asked)";
    }
}

static id FeatureSwitchAnyOverrideForKeyInner(NSString* key);

id FeatureSwitchAnyOverrideForKey(NSString* key) {
    id value = FeatureSwitchAnyOverrideForKeyInner(key);
    if ([key isKindOfClass:[NSString class]] &&
        ([key hasPrefix:@"ios_home_timeline_undo"] ||
         [key isEqualToString:@"ios_home_timeline_for_you_rewrite_enabled"])) {
        NFBNoteUndoAsk(key, value);
    }
    return value;
}

static id FeatureSwitchAnyOverrideForKeyInner(NSString* key) {
    if (![key isKindOfClass:[NSString class]]) {
        return nil;
    }

    // X's own "pull to refresh animation" on the home timeline, which its
    // server switches on for some accounts and not others: while the list is
    // pulled the top bar (tabs and logo) comes down with it, an animated X logo
    // takes the place of the logo, and the usual spinner does not show. With
    // "kemo_plain_refresh" on, the default, the switch and its variants read as
    // off, so every account refreshes the way it always did.
    //
    // 7.3.100: in 12.44 the switch is
    // "ios_home_timeline_logo_pull_to_refresh_enabled" (read from the binary of
    // the build itself); it puts a HomeRefreshLogoView in the logo's place.
    if ([key isEqualToString:@"ios_home_timeline_logo_pull_to_refresh_enabled"] ||
        [key hasPrefix:@"home_timeline_pull_to_refresh_animation"]) {
        gPullAnimationAsked++;
        if ([BHTSettings boolForKey:@"kemo_plain_refresh"]) {
            return @NO;
        }
        // Off: the rules below decide (NeoFreeBird hides the logo animation when
        // Twitter branding is on).
    }

    // iPad: phone navigation, and no quick composer, or the message bar does not
    // show (NeoFreeBird 69267f8). The quick composer stays on iPhone (7.3.69).
    if ([key isEqualToString:@"ios_ipad_phone_navigation_enabled"]) {
        return @YES;
    }
    if ([key isEqualToString:@"ios_liquid_glass_redesign_quick_composer_enabled"] &&
        (is_iPad() || [BHTSettings boolForKey:@"hide_quick_compose"])) {
        return @NO;
    }

    return BHTFeatureSwitchOverrideValue(key, ReportGenuineTabGates,
                                         ^BOOL { return AccountIsGenuinelyPremium(); });
}

// Typed views of the same override, for the bool/number and string accessors
NSNumber* FeatureSwitchOverrideValueForKey(NSString* key) {
    id override = FeatureSwitchAnyOverrideForKey(key);
    return [override isKindOfClass:NSNumber.class] ? override : nil;
}

NSString* FeatureSwitchStringOverrideForKey(NSString* key) {
    id override = FeatureSwitchAnyOverrideForKey(key);
    return [override isKindOfClass:NSString.class] ? override : nil;
}

BOOL panelIsGenuinelyAvailable(long long panelID) {
    switch (panelID) {
        case 13: { // Community Notes
            id switches = accountFeatureSwitches();
            return genuineTabGateFlag(switches,
                                      @selector(birdwatchHomePageIsEnabled)) &&
                   genuineTabGateFlag(switches, @selector(birdwatchHistoryIsEnabled));
        }
        case 15: // Premium hub
            return genuineSwitchBool(@"subscriptions_premium_hub_enabled");
        case 16: // Jobs
            return genuineSwitchBool(@"recruiting_global_jobs_hub_enabled") ||
                   genuineSwitchBool(@"recruiting_jetfuel_jobs_hub_enabled");
        case 17: { // Money
            id host =
                ((id (*)(id, SEL))objc_msgSend)(objc_getClass("T1HostViewController"),
                                                @selector(sharedHostViewController));
            id account =
                ((id (*)(id, SEL))objc_msgSend)(host, @selector(currentAccount));
            return genuineTabGateFlag(account, @selector(canAccessXPayments));
        }
        default:
            return YES;
    }
}

// [T1PanelIdentity iconImageNameForPanelID:] is where you can match panel IDs to their icons (the enum essentially)
// Claiming panels stops them from displaying
NSArray* panelIDsForDashSnapshot(NSArray* panelIDs) {
    if (!DashPanelIDQuery || !panelIDs) {
        return panelIDs;
    }

    NSMutableArray* spoofed = [panelIDs mutableCopy];
    void (^claim)(NSNumber*) = ^(NSNumber* panelID) {
        if (![spoofed containsObject:panelID]) {
            [spoofed addObject:panelID];
        }
    };

    for (NSNumber* panelID in @[@13, @15, @16, @17]) {
        if (!panelIsGenuinelyAvailable(panelID.longLongValue)) {
            claim(panelID);
        }
    }

    if ([BHTSettings boolForKey:@"hide_grok_sidebar"]) {
        claim(@14);
    }

    if (!AccountIsGenuinelyPremium()) {
        claim(@15);
    }
    claim(@17); // Money
    claim(@20); // News
    claim(@25); // Calls

    return spoofed;
}
