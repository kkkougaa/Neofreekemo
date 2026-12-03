//
//  TimelinesSettingsViewController.m
//  NeoFreeBird
//
//  Created by nyaathea
//

#import "Settings/Pages/TimelinesSettingsViewController.h"
#import "Headers/TWHeaders.h"
#import "Settings/Pages/KemoFilterListViewController.h"

extern void applyHideCustomTimelinesSetting(void);

@implementation TimelinesSettingsViewController

- (NSString*)pageKey {
    return @"timelines";
}

- (void)switchChanged:(UISwitch*)sender {
    [super switchChanged:sender];
    NSString* key = objc_getAssociatedObject(sender, @"prefKey");
    if ([key isEqualToString:@"hide_custom_timelines"]) {
        applyHideCustomTimelinesSetting();
    }
}

- (void)openFilterKeywords:(NSDictionary*)sender {
    [self.navigationController
        pushViewController:[[KemoFilterListViewController alloc]
                               initWithKind:KemoFilterListKindKeywords]
                  animated:YES];
}

- (void)openFilterPatterns:(NSDictionary*)sender {
    [self.navigationController
        pushViewController:[[KemoFilterListViewController alloc]
                               initWithKind:KemoFilterListKindPatterns]
                  animated:YES];
}

- (void)openFilterUsers:(NSDictionary*)sender {
    [self.navigationController
        pushViewController:[[KemoFilterListViewController alloc]
                               initWithKind:KemoFilterListKindUsers]
                  animated:YES];
}

@end
