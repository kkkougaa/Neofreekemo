#import <AVFoundation/AVFoundation.h>
#import "../HookHelpers.h"

static BOOL awaitingBlockAlert = NO;

BOOL UndoTweetEnabled(void);
BOOL FastBlockEnabled(void);
void PlayCustomSendSound(void);
void ShowConfirmation(void (^confirmed)(void));
// Compose account banner (kemo): on while its toggle and the unified
// experiment are both on. Display only — it names the account the composer
// itself will send as (not the app's active account), but never blocks or
// confirms a send.
BOOL ComposeAccountGuardEnabled(void);
NSString* ComposeAccountBannerText(UIViewController* composer);
// Re-reads the composer's account and updates its prompt; called on appear
// and after every account switch.
void ComposeAccountBannerRefresh(UIViewController* composer);
