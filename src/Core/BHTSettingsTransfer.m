//
//  BHTSettingsTransfer.m
//  NeoFreeBird
//
//  Created by orionblur
//

#import "Core/BHTSettingsTransfer.h"
#import "Core/BHTBundle.h"
#import "Core/BHTSettings.h"
#import "Headers/Helpers.h"

NSString* const BHTSettingsTransferErrorDomain = @"com.neofreebird.settings-transfer";

// Envelope around the settings themselves, so a JSON file picked by mistake is
// rejected with a message rather than half-applied.
static NSString* const kFormatKey = @"format";
static NSString* const kFormatValue = @"neofreebird-settings";
static NSString* const kFormatVersionKey = @"formatVersion";
static NSString* const kExportedByKey = @"exportedBy";
static NSString* const kExportedAtKey = @"exportedAt";
static NSString* const kSettingsKey = @"settings";

static const NSInteger kFormatVersion = 1;

// Preferences owned outside the settings registry. The accent colour is also
// mirrored into Twitter's own key, but that is done on apply rather than
// carried in the file.
static NSString* const kAccentColorKey = @"bh_color_theme_selectedColor";
static NSString* const kVisibleTabsKey = @"bh_tabs_visible";
// Kept in step with AppIconViewController, which trusts this key over
// UIApplication's stale alternateIconName on sideloaded installs.
static NSString* const kAppIconKey = @"bh_last_selected_app_icon";
static NSString* const kPrimaryIconSentinel = @"PrimaryIcon";

static NSArray* skippedKeys = @[@"custom_send_sound_name",
                                @"custom_refresh_pull_sound_name",
                                @"custom_refresh_pop_sound_name"];

// kemo (this fork) lists kept straight in NSUserDefaults by their own stores,
// outside the settings registry. Account logins, Spotify tokens, drafts,
// history and caches are deliberately not carried: a backup code can be
// pasted anywhere, so it holds choices only, never credentials or content.
static NSString* const kCustomColorKey = @"bh_color_theme_customColor";
static NSString* const kKemoEventsKey = @"kemo_events";               // BHTEvents
static NSString* const kKemoAliasesKey = @"kemo_account_aliases";     // BHTAliases
static NSString* const kKemoKeywordsKey = @"kemo_highlight_keywords"; // BHTKeywords
static NSString* const kKemoFilterKeywordsKey = @"kemo_filter_keywords";   // BHTFilterRules
static NSString* const kKemoFilterPatternsKey = @"kemo_filter_patterns";   // BHTFilterRules
static NSString* const kKemoFilterUsersKey = @"kemo_filter_users";         // BHTFilterRules
static NSString* const kKemoFilterExpiryKey = @"kemo_filter_keyword_expiry"; // BHTFilterRules
static NSString* const kKemoFilterUserExpiryKey = @"kemo_filter_user_expiry"; // BHTFilterRules
static NSString* const kKemoBubbleOrderKey = @"kemo_account_bubble_order"; // AccountBubbles.x

// The tab registry (every tab seen on this device) is deliberately absent: it
// is captured metadata, not a choice, and is rebuilt on launch.
static NSDictionary<NSString*, Class>* BHTExtraTransferableKeys(void) {
    static NSDictionary<NSString*, Class>* keys;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = @{
            kAccentColorKey: [NSNumber class],
            kCustomColorKey: [NSArray class],
            kVisibleTabsKey: [NSArray class],
            kAppIconKey: [NSString class],
            kKemoEventsKey: [NSArray class],
            kKemoAliasesKey: [NSDictionary class],
            kKemoKeywordsKey: [NSArray class],
            kKemoFilterKeywordsKey: [NSArray class],
            kKemoFilterPatternsKey: [NSArray class],
            kKemoFilterUsersKey: [NSArray class],
            kKemoFilterExpiryKey: [NSDictionary class],
            kKemoFilterUserExpiryKey: [NSDictionary class],
            kKemoBubbleOrderKey: [NSArray class]
        };
    });
    return keys;
}

// A registry row's type follows its default; the rows without one store the
// text shown as their subtitle.
static NSDictionary<NSString*, Class>* BHTTransferableKeyClasses(void) {
    static NSDictionary<NSString*, Class>* classes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableDictionary<NSString*, Class>* map = [NSMutableDictionary dictionary];
        for (NSString* key in [BHTSettings allPreferenceKeys]) {
            if (![skippedKeys containsObject:key]) {
                id defaultValue = [BHTSettings settingForKey:key][@"default"];
                map[key] = [defaultValue isKindOfClass:[NSNumber class]] ? [NSNumber class]
                                                                         : [NSString class];
            }
        }
        [map addEntriesFromDictionary:BHTExtraTransferableKeys()];
        classes = [map copy];
    });
    return classes;
}

// Guards against a hand-edited file: a string where a switch belongs would be
// read back as a truthy value forever after. Lists and dictionaries are
// checked down to their elements, per key.
static BOOL BHTIsEventEntry(id element) {
    if (![element isKindOfClass:[NSDictionary class]]) {
        return NO;
    }
    NSDictionary* event = element;
    return [event[@"name"] isKindOfClass:[NSString class]] && [event[@"time"] isKindOfClass:[NSNumber class]] &&
           (!event[@"handle"] || [event[@"handle"] isKindOfClass:[NSString class]]);
}

static BOOL BHTValueMatchesClass(id value, Class expected, NSString* key) {
    if (![value isKindOfClass:expected]) {
        return NO;
    }
    if (expected == [NSArray class]) {
        for (id element in (NSArray*)value) {
            BOOL ok = [key isEqualToString:kCustomColorKey]  ? [element isKindOfClass:[NSNumber class]]
                      : [key isEqualToString:kKemoEventsKey] ? BHTIsEventEntry(element)
                                                             : [element isKindOfClass:[NSString class]];
            if (!ok) {
                return NO;
            }
        }
    }
    if (expected == [NSDictionary class]) {
        for (id entryKey in (NSDictionary*)value) {
            // The temporary keywords' times are numbers; every other
            // dictionary holds strings.
            Class valueClass = ([key isEqualToString:kKemoFilterExpiryKey] || [key isEqualToString:kKemoFilterUserExpiryKey]) ? [NSNumber class] : [NSString class];
            if (![entryKey isKindOfClass:[NSString class]] ||
                ![((NSDictionary*)value)[entryKey] isKindOfClass:valueClass]) {
                return NO;
            }
        }
    }
    return YES;
}

// 7.3.213 (the user: "make every setting backed up"). Many of this fork's
// settings are written straight to NSUserDefaults by their own screens and
// hooks (cards, clicker, unified A/B mode, tab bar, lyrics, NSFW ...), outside
// the registry above, and so were missing from the backup. Every stored key
// with one of our prefixes now goes in, except the ones below: logins and
// tokens (a backup code can be pasted anywhere), files that live only on this
// device (clicker characters), and state the app measures or caches itself.
static BOOL BHTIsDeniedOwnKey(NSString* key) {
    NSString* lower = key.lowercaseString;
    for (NSString* word in @[@"token", @"cookie", @"secret", @"password", @"credential", @"auth"]) {
        if ([lower containsString:word]) return YES;
    }
    static NSArray<NSString*>* prefixes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        prefixes = @[
            // A/B follow lists, read again from the server
            @"kemo_unified_follows_", @"kemo_unified_a_follows_",
            // what was seen or read, unread numbers
            @"kemo_unified_foryou_seen", @"kemo_unified_notif_b_seen", @"kemo_unified_notif_last_read",
            @"kemo_account_unread_counts",
            // clicker characters are files on this device; the list points at them
            @"kemo_clicker_chars", @"kemo_clicker_char", @"kemo_clicker_bpm_cache",
            // fonts built on this device, layout measured on this device
            @"kemo_chirp_font", @"kemo_chirp_fonts_", @"kemo_thread_indent_measured", @"kemo_launch_accent_rgb",
            @"nfb_device_has_vertical_bar",
            // drafts, recent tweets, dumps, one-time migrations and notices
            @"nfb_draft_", @"nfb_recent", @"nfb_launch_dump_", @"nfb_key_migration_", @"nfb_undo_timeout_migration",
            @"nfb_test_alert_last_seen", @"nfb_bubble_dday_day", @"nfb_last_crash",
            // web sessions and logins
            @"nfb_web_", @"nfb_spotify_", @"nfb_musixmatch_",
            // captured tab metadata, X's own colour mirror
            @"bh_tab_registry", @"bh_color_theme_lastNativeColorOption"
        ];
    });
    for (NSString* prefix in prefixes) {
        if ([key hasPrefix:prefix]) return YES;
    }
    return NO;
}

// 7.3.214 (the user asked for the tokens too): logins go in only when the
// user picks "with logins" for that one export. The file or code then holds
// what it takes to use these accounts, which the export screen says.
static BOOL gIncludeTokens;

static BOOL BHTIsTokenKey(NSString* key) {
    static NSSet<NSString*>* keys;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = [NSSet setWithArray:@[
            @"nfb_spotify_access_token", @"nfb_spotify_refresh_token", @"nfb_spotify_token_expiry", // BHTSpotify
            @"nfb_musixmatch_token",                                                                  // BHTLyrics
            @"nfb_web_account_cookies", @"nfb_cookie_login_userids"                                   // WebSession
        ]];
    });
    return [key isKindOfClass:[NSString class]] && [keys containsObject:key];
}

static BOOL BHTIsOwnUnlistedKey(NSString* key) {
    if (![key isKindOfClass:[NSString class]]) return NO;
    BOOL ours = [key hasPrefix:@"kemo_"] || [key hasPrefix:@"nfb_"] || [key hasPrefix:@"bh_"] ||
                [key hasPrefix:@"bhtwitter_"];
    return ours && ![skippedKeys containsObject:key] && !BHTIsDeniedOwnKey(key);
}

// JSON holds strings, numbers, lists and dictionaries; data and dates are
// wrapped so they come back as what they were.
static NSString* const kDataWrapKey = @"__nfb_data";
static NSString* const kDateWrapKey = @"__nfb_date";

static id BHTEncodeValue(id value) {
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) return value;
    if ([value isKindOfClass:[NSData class]]) return @{kDataWrapKey: [(NSData*)value base64EncodedStringWithOptions:0]};
    if ([value isKindOfClass:[NSDate class]]) return @{kDateWrapKey: @([(NSDate*)value timeIntervalSince1970])};
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray* out = [NSMutableArray array];
        for (id element in (NSArray*)value) {
            id encoded = BHTEncodeValue(element);
            if (!encoded) return nil;
            [out addObject:encoded];
        }
        return out;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary* out = [NSMutableDictionary dictionary];
        for (id entryKey in (NSDictionary*)value) {
            id encoded = [entryKey isKindOfClass:[NSString class]] ? BHTEncodeValue(((NSDictionary*)value)[entryKey]) : nil;
            if (!encoded) return nil;
            out[entryKey] = encoded;
        }
        return out;
    }
    return nil;
}

static id BHTDecodeValue(id value) {
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) return value;
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray* out = [NSMutableArray array];
        for (id element in (NSArray*)value) {
            id decoded = BHTDecodeValue(element);
            if (!decoded) return nil;
            [out addObject:decoded];
        }
        return out;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary* dictionary = value;
        if (dictionary.count == 1 && [dictionary[kDataWrapKey] isKindOfClass:[NSString class]])
            return [[NSData alloc] initWithBase64EncodedString:dictionary[kDataWrapKey] options:0];
        if (dictionary.count == 1 && [dictionary[kDateWrapKey] isKindOfClass:[NSNumber class]])
            return [NSDate dateWithTimeIntervalSince1970:[dictionary[kDateWrapKey] doubleValue]];
        NSMutableDictionary* out = [NSMutableDictionary dictionary];
        for (id entryKey in dictionary) {
            id decoded = [entryKey isKindOfClass:[NSString class]] ? BHTDecodeValue(dictionary[entryKey]) : nil;
            if (!decoded) return nil;
            out[entryKey] = decoded;
        }
        return out;
    }
    return nil;
}

static NSError* BHTTransferError(BHTSettingsTransferErrorCode code, NSString* messageKey) {
    NSString* message = [[BHTBundle sharedBundle] localizedStringForKey:messageKey];
    return [NSError errorWithDomain:BHTSettingsTransferErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation BHTSettingsTransfer

#pragma mark - Export

+ (void)setIncludesTokens:(BOOL)includesTokens {
    gIncludeTokens = includesTokens;
}

+ (BOOL)includesTokens {
    return gIncludeTokens;
}

+ (NSArray<NSString*>*)transferableKeys {
    return BHTTransferableKeyClasses().allKeys;
}

+ (NSDictionary*)currentSettings {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary* settings = [NSMutableDictionary dictionary];
    [BHTTransferableKeyClasses()
        enumerateKeysAndObjectsUsingBlock:^(NSString* key, Class expected, BOOL* stop) {
            // A switch the user never touched still has a defined value, and
            // writing it out keeps the import deterministic. Text and list
            // preferences have no default worth recording.
            id value = [defaults objectForKey:key] ?: [BHTSettings settingForKey:key][@"default"];
            if (value && BHTValueMatchesClass(value, expected, key)) {
                settings[key] = value;
            }
        }];
    NSDictionary* stored = [defaults dictionaryRepresentation];
    for (NSString* key in stored) {
        if (settings[key] || BHTTransferableKeyClasses()[key]) continue;
        if (!BHTIsOwnUnlistedKey(key) && !(gIncludeTokens && BHTIsTokenKey(key))) continue;
        id encoded = BHTEncodeValue(stored[key]);
        if (encoded) settings[key] = encoded;
    }
    return [settings copy];
}

+ (NSDictionary*)exportPayload {
    NSISO8601DateFormatter* formatter = [[NSISO8601DateFormatter alloc] init];
    return @{
        kFormatKey: kFormatValue,
        kFormatVersionKey: @(kFormatVersion),
        kExportedByKey: @NFB_VERSION_STRING,
        kExportedAtKey: [formatter stringFromDate:[NSDate date]],
        kSettingsKey: [self currentSettings]
    };
}

+ (NSString*)exportFileName {
    NSDateFormatter* formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd";
    return [NSString stringWithFormat:@"NeoFreeBird-Settings-%@.json",
                                      [formatter stringFromDate:[NSDate date]]];
}

+ (NSURL*)writeExportToTemporaryDirectory:(NSError**)error {
    NSError* serializationError = nil;
    NSData* data = [NSJSONSerialization dataWithJSONObject:[self exportPayload]
                                                   options:NSJSONWritingPrettyPrinted |
                                                           NSJSONWritingSortedKeys
                                                     error:&serializationError];
    if (!data) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorWriteFailed,
                                      @"SETTINGS_EXPORT_WRITE_FAILED");
        }
        return nil;
    }

    // A fresh directory per export keeps the file name intact even while an
    // earlier picker still holds the previous one.
    NSURL* directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()]
        URLByAppendingPathComponent:[NSUUID UUID].UUIDString
                        isDirectory:YES];
    if (![[NSFileManager defaultManager] createDirectoryAtURL:directory
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil]) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorWriteFailed,
                                      @"SETTINGS_EXPORT_WRITE_FAILED");
        }
        return nil;
    }

    NSURL* fileURL = [directory URLByAppendingPathComponent:[self exportFileName]];
    if (![data writeToURL:fileURL options:NSDataWritingAtomic error:nil]) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorWriteFailed,
                                      @"SETTINGS_EXPORT_WRITE_FAILED");
        }
        return nil;
    }
    return fileURL;
}

#pragma mark - Import

+ (NSString*)exportBase64String:(NSError**)error {
    NSError* serializationError = nil;
    NSData* data = [NSJSONSerialization dataWithJSONObject:[self exportPayload]
                                                   options:NSJSONWritingSortedKeys
                                                     error:&serializationError];
    if (!data) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorWriteFailed,
                                      @"SETTINGS_EXPORT_WRITE_FAILED");
        }
        return nil;
    }
    return [data base64EncodedStringWithOptions:0];
}

+ (NSInteger)importSettingsFromData:(NSData*)data error:(NSError**)error {
    if (!data) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorUnreadableFile,
                                      @"SETTINGS_TRANSFER_UNREADABLE_FILE");
        }
        return -1;
    }

    id payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![payload isKindOfClass:[NSDictionary class]] ||
        ![payload[kFormatKey] isEqual:kFormatValue] ||
        ![payload[kSettingsKey] isKindOfClass:[NSDictionary class]]) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorMalformedFile,
                                      @"SETTINGS_TRANSFER_MALFORMED_FILE");
        }
        return -1;
    }

    NSDictionary* imported = payload[kSettingsKey];
    NSDictionary<NSString*, Class>* expectedClasses = BHTTransferableKeyClasses();
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray<NSString*>* applied = [NSMutableArray array];

    [imported enumerateKeysAndObjectsUsingBlock:^(NSString* key, id value, BOOL* stop) {
        Class expected = [key isKindOfClass:[NSString class]] ? expectedClasses[key] : nil;
        if (!expected && (BHTIsOwnUnlistedKey(key) || BHTIsTokenKey(key))) {
            // One of this fork's own stored settings (see BHTIsOwnUnlistedKey).
            id decoded = BHTDecodeValue(value);
            if (decoded) {
                [defaults setObject:decoded forKey:key];
                [applied addObject:key];
            }
            return;
        }
        // Unknown keys are skipped rather than written through: an export from a
        // newer build should still import everything this one understands.
        if (!expected || ![key isKindOfClass:[NSString class]] ||
            !BHTValueMatchesClass(value, expected, key)) {
            return;
        }
        [defaults setObject:value forKey:key];
        [applied addObject:key];
    }];

    if (applied.count == 0) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorNoRecognisedSettings,
                                      @"SETTINGS_TRANSFER_NO_SETTINGS");
        }
        return -1;
    }

    [defaults synchronize];
    [self applySideEffectsForImportedKeys:applied];
    return (NSInteger)applied.count;
}

+ (NSInteger)importSettingsFromFileAtURL:(NSURL*)url error:(NSError**)error {
    // Files handed over by the document picker live outside our sandbox until
    // the copy is made.
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSData* data = [NSData dataWithContentsOfURL:url];
    if (scoped) {
        [url stopAccessingSecurityScopedResource];
    }
    return [self importSettingsFromData:data error:error];
}

+ (NSInteger)importSettingsFromBase64String:(NSString*)string error:(NSError**)error {
    if (string.length == 0) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorMalformedFile,
                                      @"SETTINGS_TRANSFER_MALFORMED_FILE");
        }
        return -1;
    }
    NSString* trimmed =
        [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSData* data = [[NSData alloc] initWithBase64EncodedString:trimmed
                                                      options:NSDataBase64DecodingIgnoreUnknownCharacters];
    if (!data) {
        if (error) {
            *error = BHTTransferError(BHTSettingsTransferErrorMalformedFile,
                                      @"SETTINGS_TRANSFER_MALFORMED_FILE");
        }
        return -1;
    }
    return [self importSettingsFromData:data error:error];
}

// Most preferences are read straight from NSUserDefaults on use, but the accent
// colour and the app icon are held elsewhere as well and have to be pushed.
+ (void)applySideEffectsForImportedKeys:(NSArray<NSString*>*)keys {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];

    if ([keys containsObject:kAccentColorKey]) {
        NSInteger option = [defaults integerForKey:kAccentColorKey];
        changeTwitterColor(option == -1 ? 0 : option);
    }

    if ([keys containsObject:kAppIconKey] &&
        [UIApplication sharedApplication].supportsAlternateIcons) {
        NSString* iconName = [defaults stringForKey:kAppIconKey];
        NSString* toSet = [iconName isEqualToString:kPrimaryIconSentinel] ? nil : iconName;
        [[UIApplication sharedApplication] setAlternateIconName:toSet
                                              completionHandler:^(NSError* error){}];
    }
}

+ (void)resetAllSettings {
    // Go through BHTSettings to reset all settings to their default values
    for (NSString* key in [BHTSettings allPreferenceKeys]) {
        id defaultValue = [BHTSettings settingForKey:key][@"default"];
        if (defaultValue) {
            [[NSUserDefaults standardUserDefaults] setObject:defaultValue forKey:key];
        } else {
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
        }
    }
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self applySideEffectsForImportedKeys:[BHTSettingsTransfer transferableKeys]];
}

@end
