#import <UIKit/UIKit.h>

// 7.3.195: one haptic rule for the A/B features, so the same kind of moment
// always feels the same:
//   Select - moving between A and B (a picker, a switch): the selection tick.
//   Tap    - a button in our own sheets or signs: a light tap.
//   Commit - a long press that opens a sheet or changes a mode: a medium knock.
//   Warn   - something was stopped or not sent: the warning pattern.
// Main thread only, like the UIKit generators themselves.

static inline void NFBHapticSelect(void) {
    static UISelectionFeedbackGenerator* generator;
    if (!generator) generator = [UISelectionFeedbackGenerator new];
    [generator selectionChanged];
    [generator prepare];
}

static inline void NFBHapticTap(void) {
    static UIImpactFeedbackGenerator* generator;
    if (!generator) generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [generator impactOccurred];
    [generator prepare];
}

static inline void NFBHapticCommit(void) {
    static UIImpactFeedbackGenerator* generator;
    if (!generator) generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [generator impactOccurred];
    [generator prepare];
}

static inline void NFBHapticWarn(void) {
    static UINotificationFeedbackGenerator* generator;
    if (!generator) generator = [UINotificationFeedbackGenerator new];
    [generator notificationOccurred:UINotificationFeedbackTypeWarning];
    [generator prepare];
}
