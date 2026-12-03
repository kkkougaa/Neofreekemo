//
//  BHTFilterRules.h
//  NeoFreeBird
//

#import <Foundation/Foundation.h>

// The user's own timeline filter: plain keywords, regular expressions and
// author usernames whose posts are hidden from timelines. Stored locally in
// NSUserDefaults (one array per list) and edited in the timelines settings,
// the same shape as BHTKeywords' highlight list.
@interface BHTFilterRules : NSObject

+ (NSArray<NSString*>*)keywords;
+ (void)setKeywords:(NSArray<NSString*>*)keywords;

+ (NSArray<NSString*>*)patterns;
+ (void)setPatterns:(NSArray<NSString*>*)patterns;

+ (NSArray<NSString*>*)users;
+ (void)setUsers:(NSArray<NSString*>*)users;

+ (BOOL)hasRules;

// Changes whenever any list does, so verdicts memoized against the rules can
// be dropped (the timeline filter context carries it).
+ (NSUInteger)rulesHash;

// Whether the text contains a keyword (case-insensitive) or matches one of
// the regular expressions (also case-insensitive). A pattern that does not
// compile is skipped, never treated as a match.
+ (BOOL)textMatches:(NSString*)text;

// Whether the username is on the user list, ignoring case and a leading "@"
// on either side.
+ (BOOL)usernameMatches:(NSString*)username;

@end
