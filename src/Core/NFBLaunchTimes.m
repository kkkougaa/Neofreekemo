//
//  NFBLaunchTimes.m
//  NeoFreeBird
//

#import <sys/sysctl.h>
#import <unistd.h>
#import "Core/NFBLaunchTimes.h"

static NSMutableArray<NSString*>* gSteps;
static NSMutableSet<NSString*>* gSeen;

// When the system started this process, in seconds since 1970; 0 when unknown.
static NSTimeInterval ProcessStart(void) {
    struct kinfo_proc info;
    size_t size = sizeof(info);
    int name[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    if (sysctl(name, 4, &info, &size, NULL, 0) != 0 || size == 0) {
        return 0;
    }
    struct timeval start = info.kp_proc.p_starttime;
    return start.tv_sec + start.tv_usec / 1000000.0;
}

void NFBLaunchStep(NSString* step) {
    if (!gSteps) {
        gSteps = [NSMutableArray array];
        gSeen = [NSMutableSet set];
    }
    if ([gSeen containsObject:step]) {
        return;
    }
    [gSeen addObject:step];
    static NSTimeInterval start;
    if (start == 0) {
        start = ProcessStart();
    }
    [gSteps addObject:start > 0 ? [NSString stringWithFormat:@"%@ %.2fs", step, [NSDate date].timeIntervalSince1970 - start]
                                : [NSString stringWithFormat:@"%@ ?", step]];
}

NSString* NFBLaunchTimesText(void) {
    // iOS can start the process ahead of the tap; the first numbers then count that wait too.
    BOOL prewarmed = NSProcessInfo.processInfo.environment[@"ActivePrewarm"] != nil;
    return [NSString stringWithFormat:@"%@%@", gSteps.count ? [gSteps componentsJoinedByString:@" | "] : @"(none)",
                                      prewarmed ? @" (prewarmed by iOS)" : @""];
}
