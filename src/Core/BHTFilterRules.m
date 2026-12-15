//
//  BHTFilterRules.m
//  NeoFreeBird
//

#import "Core/BHTFilterRules.h"

static NSString* const kFilterKeywordsKey = @"kemo_filter_keywords";
static NSString* const kFilterPatternsKey = @"kemo_filter_patterns";
static NSString* const kFilterUsersKey = @"kemo_filter_users";
// keyword -> NSNumber (seconds since 1970) for the temporary keywords only.
static NSString* const kFilterKeywordExpiryKey = @"kemo_filter_keyword_expiry";
// username -> NSNumber (seconds since 1970) for the temporary users only.
static NSString* const kFilterUserExpiryKey = @"kemo_filter_user_expiry";
static NSString* const kFilterSnoozeKey = @"kemo_filter_snooze_until";

@implementation BHTFilterRules

+ (NSArray<NSString*>*)listForKey:(NSString*)key {
    NSArray* list = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    return [list isKindOfClass:[NSArray class]] ? list : @[];
}

+ (void)setList:(NSArray<NSString*>*)list forKey:(NSString*)key {
    [[NSUserDefaults standardUserDefaults] setObject:list ?: @[] forKey:key];
}

+ (NSDictionary<NSString*, NSNumber*>*)keywordExpiries {
    NSDictionary* expiries = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kFilterKeywordExpiryKey];
    return [expiries isKindOfClass:[NSDictionary class]] ? expiries : @{};
}

static BOOL KeywordIsExpired(NSString* keyword, NSDictionary<NSString*, NSNumber*>* expiries, NSTimeInterval now) {
    NSNumber* until = expiries[keyword];
    return [until isKindOfClass:[NSNumber class]] && until.doubleValue <= now;
}

+ (NSArray<NSString*>*)keywords {
    NSArray<NSString*>* stored = [self listForKey:kFilterKeywordsKey];
    NSDictionary<NSString*, NSNumber*>* expiries = [self keywordExpiries];
    if (expiries.count == 0) {
        return stored;
    }
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSMutableArray<NSString*>* active = [NSMutableArray arrayWithCapacity:stored.count];
    for (NSString* keyword in stored) {
        if (!KeywordIsExpired(keyword, expiries, now)) {
            [active addObject:keyword];
        }
    }
    return active;
}

+ (void)setKeywords:(NSArray<NSString*>*)keywords {
    [self setList:keywords forKey:kFilterKeywordsKey];
    // A removed keyword's time goes with it.
    NSMutableDictionary* expiries = [[self keywordExpiries] mutableCopy];
    for (NSString* keyword in expiries.allKeys) {
        if (![keywords containsObject:keyword]) {
            [expiries removeObjectForKey:keyword];
        }
    }
    [[NSUserDefaults standardUserDefaults] setObject:expiries forKey:kFilterKeywordExpiryKey];
}

+ (NSDate*)expiryForKeyword:(NSString*)keyword {
    NSNumber* until = [self keywordExpiries][keyword];
    return [until isKindOfClass:[NSNumber class]] ? [NSDate dateWithTimeIntervalSince1970:until.doubleValue] : nil;
}

+ (void)setExpiry:(NSDate*)expiry forKeyword:(NSString*)keyword {
    if (keyword.length == 0) {
        return;
    }
    NSMutableDictionary* expiries = [[self keywordExpiries] mutableCopy];
    if (expiry) {
        expiries[keyword] = @(expiry.timeIntervalSince1970);
    } else {
        [expiries removeObjectForKey:keyword];
    }
    [[NSUserDefaults standardUserDefaults] setObject:expiries forKey:kFilterKeywordExpiryKey];
}

+ (void)removeExpiredKeywords {
    NSDictionary<NSString*, NSNumber*>* expiries = [self keywordExpiries];
    if (expiries.count == 0) {
        return;
    }
    NSArray<NSString*>* stored = [self listForKey:kFilterKeywordsKey];
    NSArray<NSString*>* active = [self keywords];
    if (active.count != stored.count) {
        [self setKeywords:active];
    }
}

+ (NSArray<NSString*>*)patterns {
    return [self listForKey:kFilterPatternsKey];
}

+ (void)setPatterns:(NSArray<NSString*>*)patterns {
    [self setList:patterns forKey:kFilterPatternsKey];
}

+ (NSDictionary<NSString*, NSNumber*>*)userExpiries {
    NSDictionary* expiries = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kFilterUserExpiryKey];
    return [expiries isKindOfClass:[NSDictionary class]] ? expiries : @{};
}

+ (NSArray<NSString*>*)users {
    NSArray<NSString*>* stored = [self listForKey:kFilterUsersKey];
    NSDictionary<NSString*, NSNumber*>* expiries = [self userExpiries];
    if (expiries.count == 0) {
        return stored;
    }
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSMutableArray<NSString*>* active = [NSMutableArray arrayWithCapacity:stored.count];
    for (NSString* user in stored) {
        if (!KeywordIsExpired(user, expiries, now)) {
            [active addObject:user];
        }
    }
    return active;
}

+ (void)setUsers:(NSArray<NSString*>*)users {
    [self setList:users forKey:kFilterUsersKey];
    NSMutableDictionary* expiries = [[self userExpiries] mutableCopy];
    for (NSString* user in expiries.allKeys) {
        if (![users containsObject:user]) {
            [expiries removeObjectForKey:user];
        }
    }
    [[NSUserDefaults standardUserDefaults] setObject:expiries forKey:kFilterUserExpiryKey];
}

+ (NSDate*)expiryForUser:(NSString*)username {
    NSNumber* until = [self userExpiries][username];
    return [until isKindOfClass:[NSNumber class]] ? [NSDate dateWithTimeIntervalSince1970:until.doubleValue] : nil;
}

+ (void)setExpiry:(NSDate*)expiry forUser:(NSString*)username {
    if (username.length == 0) {
        return;
    }
    NSMutableDictionary* expiries = [[self userExpiries] mutableCopy];
    if (expiry) {
        expiries[username] = @(expiry.timeIntervalSince1970);
    } else {
        [expiries removeObjectForKey:username];
    }
    [[NSUserDefaults standardUserDefaults] setObject:expiries forKey:kFilterUserExpiryKey];
}

+ (void)removeExpiredUsers {
    if ([self userExpiries].count == 0) {
        return;
    }
    NSArray<NSString*>* stored = [self listForKey:kFilterUsersKey];
    NSArray<NSString*>* active = [self users];
    if (active.count != stored.count) {
        [self setUsers:active];
    }
}

+ (BOOL)addUser:(NSString*)username duration:(NSTimeInterval)seconds {
    NSString* name = [username stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([name hasPrefix:@"@"]) {
        name = [name substringFromIndex:1];
    }
    if (name.length == 0) {
        return NO;
    }
    [self removeExpiredUsers];
    NSArray<NSString*>* stored = [self listForKey:kFilterUsersKey];
    for (NSString* existing in stored) {
        if ([existing caseInsensitiveCompare:name] == NSOrderedSame) {
            // A user hidden for good stays hidden for good.
            if ([self expiryForUser:existing]) {
                [self setExpiry:seconds > 0 ? [NSDate dateWithTimeIntervalSinceNow:seconds] : nil forUser:existing];
            }
            return YES;
        }
    }
    [self setUsers:[stored arrayByAddingObject:name]];
    [self setExpiry:seconds > 0 ? [NSDate dateWithTimeIntervalSinceNow:seconds] : nil forUser:name];
    return YES;
}

+ (NSDate*)snoozedUntil {
    double until = [[NSUserDefaults standardUserDefaults] doubleForKey:kFilterSnoozeKey];
    if (until <= [NSDate date].timeIntervalSince1970) {
        return nil;
    }
    return [NSDate dateWithTimeIntervalSince1970:until];
}

+ (void)snoozeForDuration:(NSTimeInterval)seconds {
    [[NSUserDefaults standardUserDefaults] setDouble:[NSDate date].timeIntervalSince1970 + seconds
                                              forKey:kFilterSnoozeKey];
}

+ (void)endSnooze {
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kFilterSnoozeKey];
}

+ (BOOL)isSnoozed {
    return [self snoozedUntil] != nil;
}

+ (BOOL)hasRules {
    return [self keywords].count > 0 || [self patterns].count > 0 || [self users].count > 0;
}

+ (NSUInteger)rulesHash {
    NSUInteger hash = 0;
    for (NSArray<NSString*>* list in @[ [self keywords], [self patterns], [self users] ]) {
        for (NSString* entry in list) {
            hash = hash * 31 + entry.hash;
        }
        hash = hash * 31 + list.count;
    }
    return hash;
}

// Compiled patterns, rebuilt only when the rules change: the timeline asks
// once per uncached tweet, and compiling on every call would be waste.
+ (NSArray<NSRegularExpression*>*)compiledPatterns {
    static NSArray<NSRegularExpression*>* compiled;
    static NSUInteger compiledHash;
    NSUInteger hash = [self rulesHash];
    if (compiled && compiledHash == hash) {
        return compiled;
    }
    NSMutableArray<NSRegularExpression*>* built = [NSMutableArray array];
    for (NSString* pattern in [self patterns]) {
        if (pattern.length == 0) {
            continue;
        }
        NSRegularExpression* regex =
            [NSRegularExpression regularExpressionWithPattern:pattern
                                                      options:NSRegularExpressionCaseInsensitive
                                                        error:nil];
        if (regex) {
            [built addObject:regex];
        }
    }
    compiled = [built copy];
    compiledHash = hash;
    return compiled;
}

+ (BOOL)textMatches:(NSString*)text {
    if (text.length == 0) {
        return NO;
    }
    for (NSString* keyword in [self keywords]) {
        if (keyword.length > 0 &&
            [text rangeOfString:keyword options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    for (NSRegularExpression* regex in [self compiledPatterns]) {
        if ([regex firstMatchInString:text
                              options:0
                                range:NSMakeRange(0, text.length)]) {
            return YES;
        }
    }
    return NO;
}

+ (BOOL)usernameMatches:(NSString*)username {
    if (username.length == 0) {
        return NO;
    }
    NSString* candidate = [username hasPrefix:@"@"] ? [username substringFromIndex:1] : username;
    for (NSString* entry in [self users]) {
        NSString* listed = [entry hasPrefix:@"@"] ? [entry substringFromIndex:1] : entry;
        if (listed.length > 0 && [listed caseInsensitiveCompare:candidate] == NSOrderedSame) {
            return YES;
        }
    }
    return NO;
}

@end
