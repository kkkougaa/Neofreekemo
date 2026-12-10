#import "Launch.h"

UIColor* twitterColor(void) {
    static UIColor* color;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        color = [UIColor colorWithRed:29.0 / 255.0
                                green:155.0 / 255.0
                                 blue:240.0 / 255.0
                                alpha:1.0];
    });
    return color;
}

// MARK: - Launch screen in the main colour
//
// With "blue launch screen" on, the launch screen takes the user's main colour
// instead of fixed Twitter blue. While the launch screen is up X's colour
// palette may not be loaded yet (CurrentAccentColor would fall back to system
// blue), so the colour is remembered as RGB once the app is running and read
// back from there at the next launch.

static NSString* const kLaunchAccentKey = @"kemo_launch_accent_rgb";

UIColor* LaunchScreenColor(void) {
    NSArray* rgb = [[NSUserDefaults standardUserDefaults] arrayForKey:kLaunchAccentKey];
    if (rgb.count == 3 && [rgb[0] isKindOfClass:[NSNumber class]] &&
        [rgb[1] isKindOfClass:[NSNumber class]] && [rgb[2] isKindOfClass:[NSNumber class]]) {
        return [UIColor colorWithRed:[rgb[0] doubleValue]
                               green:[rgb[1] doubleValue]
                                blue:[rgb[2] doubleValue]
                               alpha:1.0];
    }
    return twitterColor();
}

// Main thread only: CurrentAccentColor asks X's colour settings.
static void RememberLaunchColor(void) {
    UIColor* accent = CurrentAccentColor();
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![accent getRed:&r green:&g blue:&b alpha:&a]) {
        return;
    }
    NSArray* rgb = @[ @(r), @(g), @(b) ];
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    // Written only when it changed: the write itself posts the defaults
    // notification that brings us back here.
    if (![[defaults arrayForKey:kLaunchAccentKey] isEqualToArray:rgb]) {
        [defaults setObject:rgb forKey:kLaunchAccentKey];
    }
}

void StartRememberingLaunchColor(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter* center = [NSNotificationCenter defaultCenter];
        // queue:nil (see CLAUDE.md), then over to the main thread.
        for (NSNotificationName name in @[ UIApplicationDidBecomeActiveNotification,
                                           NSUserDefaultsDidChangeNotification ]) {
            [center addObserverForName:name
                                object:nil
                                 queue:nil
                            usingBlock:^(NSNotification* note) {
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    RememberLaunchColor();
                                });
                            }];
        }
    });
}
