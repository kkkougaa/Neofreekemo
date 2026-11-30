//
//  BHTSpotify.h
//  NeoFreeBird
//

#import <Foundation/Foundation.h>

// Spotify login (authorization code + PKCE, so no client secret is stored) and the
// currently playing track. Talks to Spotify only; nothing here touches X.
@interface BHTSpotify : NSObject

+ (instancetype)shared;

// The app's Client ID from the Spotify developer dashboard, kept in the kemo settings.
@property (nonatomic, copy, readonly) NSString* clientID;
@property (nonatomic, readonly) BOOL isConnected;
// How the last now-playing check went, in a few words (shown in the kemo settings).
@property (nonatomic, copy, readonly) NSString* lastStatus;
// From the last now-playing answer: whether it is actually playing (a paused track still
// comes back with its title), and where in the track it was, both read when the answer came.
@property (nonatomic, readonly) BOOL lastIsPlaying;
@property (nonatomic, readonly) NSTimeInterval lastProgress;
@property (nonatomic, readonly) NSTimeInterval lastDuration;
// The album of the last track (for the lyrics lookup), nil for an episode.
@property (nonatomic, copy, readonly) NSString* lastAlbum;
// Spotify's id of the last track (Musixmatch matches lyrics by it), nil for an episode.
@property (nonatomic, copy, readonly) NSString* lastTrackID;
// The recording's ISRC (BiniLyrics files lyrics under it), nil when Spotify gives none.
@property (nonatomic, copy, readonly) NSString* lastISRC;
@property (nonatomic, strong, readonly) NSDate* lastAnswerAt;

// Opens Spotify's login page; the completion runs on the main queue.
- (void)loginWithCompletion:(void (^)(NSError* error))completion;
- (void)logout;

// Calls back on the main queue. A nil title with no error means nothing is playing.
- (void)fetchCurrentlyPlaying:(void (^)(NSString* title, NSString* artist, NSString* shareURL,
                                        NSError* error))completion;

@end
