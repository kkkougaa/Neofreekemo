//
//  BHTFilterRules.h
//  NeoFreeBird
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The user's own timeline filter: plain keywords, regular expressions and
// author usernames whose posts are hidden from timelines. Stored locally in
// NSUserDefaults (one array per list) and edited in the timelines settings,
// the same shape as BHTKeywords' highlight list.
@interface BHTFilterRules : NSObject

// The keywords in force now: a keyword whose time is up is left out.
+ (NSArray<NSString*>*)keywords;
+ (void)setKeywords:(NSArray<NSString*>*)keywords;

// Temporary keywords (a spoiler mute): when a keyword stops hiding posts, or
// nil for a keyword that stays until it is removed. Kept beside the list as
// seconds since 1970, so the settings backup code can carry it as JSON.
+ (nullable NSDate*)expiryForKeyword:(NSString*)keyword;
+ (void)setExpiry:(nullable NSDate*)expiry forKeyword:(NSString*)keyword;

// Takes the keywords whose time is up off the stored list (the settings page
// calls it; the timeline only skips them, so it never writes defaults).
+ (void)removeExpiredKeywords;

+ (NSArray<NSString*>*)patterns;
+ (void)setPatterns:(NSArray<NSString*>*)patterns;

// The usernames in force now (a temporary one whose time is up is left out).
+ (NSArray<NSString*>*)users;
+ (void)setUsers:(NSArray<NSString*>*)users;

// Temporary users, like the temporary keywords (7.3.224: the tweet share
// sheet's "hide for 24 hours").
+ (nullable NSDate*)expiryForUser:(NSString*)username;
+ (void)setExpiry:(nullable NSDate*)expiry forUser:(NSString*)username;
+ (void)removeExpiredUsers;

// Adds the user (no "@") for the given time, or keeps one already listed and
// only gives it the new time if it had one. Returns NO for an empty name.
+ (BOOL)addTemporaryUser:(NSString*)username duration:(NSTimeInterval)seconds;

// A pause of the whole filter (7.3.224): while it lasts, nothing is hidden by
// it. Not part of the settings backup.
+ (nullable NSDate*)snoozedUntil;
+ (void)snoozeForDuration:(NSTimeInterval)seconds;
+ (void)endSnooze;
+ (BOOL)isSnoozed;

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

NS_ASSUME_NONNULL_END
