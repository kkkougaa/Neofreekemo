//
//  TweetLayout.x
//  NeoFreeBird
//

#import "Core/NFBLaunchTimes.h"
#import "HookHelpers.h"

// MARK: - After X has laid a tweet out

// The one layout hook on the tweet view. Each step lives in its own file; the order is the
// one the four separate hooks ran in until 7.3.239 (the photo moves first, and the lines
// and marks are fitted to where things ended up).
extern void NFBCornerMediaAfterLayout(UIView* tweet);     // CompactMedia.x
extern void NFBTidyConnectorsAfterLayout(UIView* tweet);  // ConnectorTidy.x
extern void NFBHighlightAfterLayout(UIView* tweet);       // KeywordHighlight.x
extern void NFBDimActionsAfterLayout(UIView* tweet);      // Readability.x

%hook T1StandardStatusView

- (void)layoutSubviews {
    %orig;
    UIView* tweet = (UIView*)self;
    NFBCornerMediaAfterLayout(tweet);
    NFBTidyConnectorsAfterLayout(tweet);
    NFBHighlightAfterLayout(tweet);
    NFBDimActionsAfterLayout(tweet);
    static BOOL noted;
    if (!noted && tweet.window) {
        noted = YES;
        NFBLaunchStep(@"first tweet");
    }
}

%end
