//
//  BHTLyrics.h
//  NeoFreeBird
//

#import <Foundation/Foundation.h>

// Time-synced lyrics for the Spotify song, asked of four sources in turn until one has them:
//
//   1. BiniLyrics  (lrc.red by ISRC, else lyrics-api.binimum.org)  Apple Music's TTML, often by word
//   2. Musixmatch  (apic-appmobile.musixmatch.com)  Spotify's catalogue; word timing for part
//   3. Unison      (unison.boidu.dev)  hand-timed TTML, a small catalogue
//   4. LRCLIB      (lrclib.net)  open LRC, line timing only
//
// Only the song (title, artist, album, length, ISRC, and Spotify's track id for Musixmatch) is sent;
// nothing about the user or X. Musixmatch is reached with an anonymous token that its API hands
// out to its own app; it is an unofficial way in and may stop working or refuse at any time.
// The endpoints and their parameters follow Vitrine (github.com/My-Name-Is-Jeff/vitrine,
// GPL-3.0, a fork of spoti.pw 0.21.1, the Chroma mod's last GPL release by Vojtech Skopek).
// The parsing here is this tweak's own.

@interface BHTLyricWord : NSObject
@property (nonatomic, copy) NSString* text;
@property (nonatomic, assign) NSTimeInterval start;
@property (nonatomic, assign) NSTimeInterval end;
// Written straight after the word before, with no space (a syllable, or CJK).
@property (nonatomic, assign) BOOL joined;
@end

@interface BHTLyricLine : NSObject
@property (nonatomic, copy) NSString* text;
@property (nonatomic, assign) NSTimeInterval start;
// 0 when the source gives only start times (LRC).
@property (nonatomic, assign) NSTimeInterval end;
// nil when the source times only whole lines.
@property (nonatomic, copy) NSArray<BHTLyricWord*>* words;
@end

@interface BHTLyrics : NSObject

// Calls back on the main queue with the lines sorted by start (nil when no source had timed
// lyrics) and a few words for the shake dump ("BiniLyrics word, 52 lines" / "none: …").
// An answer, found or not, is kept for the run unless every source failed on the network.
+ (void)fetchForTrackID:(NSString*)trackID
                   isrc:(NSString*)isrc
                  title:(NSString*)title
                 artist:(NSString*)artist
                  album:(NSString*)album
               duration:(NSTimeInterval)duration
             completion:(void (^)(NSArray<BHTLyricLine*>* lines, NSString* note))completion;

// Parsers, exposed for testing.
+ (NSArray<BHTLyricLine*>*)linesFromLRC:(NSString*)lrc;
+ (NSArray<BHTLyricLine*>*)linesFromTTML:(NSString*)ttml;

@end
