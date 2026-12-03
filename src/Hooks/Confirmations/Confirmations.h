#import <AVFoundation/AVFoundation.h>
#import "../HookHelpers.h"

static BOOL awaitingBlockAlert = NO;

BOOL UndoTweetEnabled(void);
BOOL FastBlockEnabled(void);
void PlayCustomSendSound(void);
void ShowConfirmation(void (^confirmed)(void));
// Compose account banner (kemo): on while its toggle and the unified
// experiment are both on. Display only — it names the account in use in
// the composer, but never blocks or confirms a send.
BOOL ComposeAccountGuardEnabled(void);
NSString* ComposeAccountTitle(void);
// "Posting as @account" in the current language, or empty when the
// account's name could not be read.
NSString* ComposeAccountBannerText(void);
