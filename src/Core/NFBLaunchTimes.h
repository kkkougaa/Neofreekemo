//
//  NFBLaunchTimes.h
//  NeoFreeBird
//

#import <Foundation/Foundation.h>

// Notes how long after the process started `step` was reached, once per step.
// Main thread only.
void NFBLaunchStep(NSString* step);
// For the shake dump.
NSString* NFBLaunchTimesText(void);
