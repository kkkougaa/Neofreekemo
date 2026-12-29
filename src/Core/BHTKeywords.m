//
//  BHTKeywords.m
//  NeoFreeBird
//

#import "Core/BHTKeywords.h"

static NSString* const kKeywordsKey = @"kemo_highlight_keywords";

@implementation BHTKeywords

+ (NSArray<NSString*>*)all {
    return [[NSUserDefaults standardUserDefaults] arrayForKey:kKeywordsKey] ?: @[];
}

+ (void)setAll:(NSArray<NSString*>*)keywords {
    [[NSUserDefaults standardUserDefaults] setObject:keywords ?: @[] forKey:kKeywordsKey];
}

+ (BOOL)textMatches:(NSString*)text {
    if (text.length == 0) {
        return NO;
    }
    NSArray<NSString*>* keywords = [self all];
    if (keywords.count == 0) {
        return NO;
    }
    // A tweet is laid out many times over; the answer for its text is kept until the words
    // change (here or by a settings import, so the list itself is compared).
    static NSCache<NSString*, NSNumber*>* answers;
    static NSArray<NSString*>* answeredFor;
    @synchronized(self) {
        if (!answers) {
            answers = [NSCache new];
            answers.countLimit = 1000;
        }
        if (![answeredFor isEqualToArray:keywords]) {
            [answers removeAllObjects];
            answeredFor = [keywords copy];
        }
        NSNumber* known = [answers objectForKey:text];
        if (known) {
            return known.boolValue;
        }
        BOOL matches = NO;
        for (NSString* keyword in keywords) {
            if (keyword.length > 0 &&
                [text rangeOfString:keyword options:NSCaseInsensitiveSearch].location != NSNotFound) {
                matches = YES;
                break;
            }
        }
        [answers setObject:@(matches) forKey:[text copy]];
        return matches;
    }
}

@end
