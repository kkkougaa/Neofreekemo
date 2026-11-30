//
//  BHTLyrics.h
//  NeoFreeBird
//

#import <Foundation/Foundation.h>

// Time-synced lyrics for a song, from LRCLIB (lrclib.net: open, no key). Only the title,
// artist, album and length are sent there. Talks to LRCLIB only; nothing here touches X.
@interface BHTLyrics : NSObject

// Calls back on the main queue. `times` (seconds, ascending) and `lines` have the same
// length; an empty line is a gap in the singing. Both are nil when no synced lyrics were
// found (the song is instrumental, unknown, or only has plain lyrics); `note` then says
// which in a few words, for the shake dump. Answers, found or not, are kept for the run.
+ (void)fetchForTitle:(NSString*)title
               artist:(NSString*)artist
                album:(NSString*)album
             duration:(NSTimeInterval)duration
           completion:(void (^)(NSArray<NSNumber*>* times, NSArray<NSString*>* lines,
                                NSString* note))completion;

// The lines of an LRC text ("[01:23.45] words"), sorted by time. Exposed for testing.
+ (void)parseLRC:(NSString*)lrc
           times:(NSArray<NSNumber*>* __autoreleasing*)times
           lines:(NSArray<NSString*>* __autoreleasing*)lines;

@end
