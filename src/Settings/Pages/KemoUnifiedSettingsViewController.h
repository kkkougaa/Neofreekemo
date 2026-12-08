#import "Settings/ModernSettingsPageViewController.h"

// 7.3.191: every setting of the A/B unified mode on one page, with a picture
// on top of what the mode shows.
@interface KemoUnifiedSettingsViewController : ModernSettingsPageViewController
@end

// The settings list's icon for this page (two overlapping account circles).
UIImage* NFBUnifiedSettingsIcon(CGFloat side, UIColor* glyph);
