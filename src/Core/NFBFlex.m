//
//  NFBFlex.m
//  NeoFreeBird
//

#import "Core/NFBFlex.h"

#import <dlfcn.h>
#import <objc/runtime.h>

#import "Headers/TWHeaders.h"

void NFBFlexShow(void) {
    if (!objc_getClass("FLEXManager")) {
        NSString* path = [[NSBundle mainBundle].privateFrameworksPath stringByAppendingPathComponent:@"libbhFLEX.dylib"];
        if (!dlopen(path.fileSystemRepresentation, RTLD_NOW)) {
            NSLog(@"[NeoFreeBird] FLEX did not load: %s", dlerror() ?: "?");
        }
    }
    [[objc_getClass("FLEXManager") sharedManager] showExplorer];
}

void NFBFlexHide(void) {
    [[objc_getClass("FLEXManager") sharedManager] hideExplorer];
}
