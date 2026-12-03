//
//  BHTFilterRules.m
//  NeoFreeBird
//

#import "Core/BHTFilterRules.h"

static NSString* const kFilterKeywordsKey = @"kemo_filter_keywords";
static NSString* const kFilterPatternsKey = @"kemo_filter_patterns";
static NSString* const kFilterUsersKey = @"kemo_filter_users";

@implementation BHTFilterRules

+ (NSArray<NSString*>*)listForKey:(NSString*)key {
    NSArray* list = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    return [list isKindOfClass:[NSArray class]] ? list : @[];
}

+ (void)setList:(NSArray<NSString*>*)list forKey:(NSString*)key {
    [[NSUserDefaults standardUserDefaults] setObject:list ?: @[] forKey:key];
}

+ (NSArray<NSString*>*)keywords {
    return [self listForKey:kFilterKeywordsKey];
}

+ (void)setKeywords:(NSArray<NSString*>*)keywords {
    [self setList:keywords forKey:kFilterKeywordsKey];
}

+ (NSArray<NSString*>*)patterns {
    return [self listForKey:kFilterPatternsKey];
}

+ (void)setPatterns:(NSArray<NSString*>*)patterns {
    [self setList:patterns forKey:kFilterPatternsKey];
}

+ (NSArray<NSString*>*)users {
    return [self listForKey:kFilterUsersKey];
}

+ (void)setUsers:(NSArray<NSString*>*)users {
    [self setList:users forKey:kFilterUsersKey];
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
