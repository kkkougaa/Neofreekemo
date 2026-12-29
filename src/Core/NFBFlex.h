//
//  NFBFlex.h
//  NeoFreeBird
//

#import <Foundation/Foundation.h>

// The FLEX inspector (debug mode). The IPA carries libbhFLEX.dylib, but nothing
// loads it at launch (scripts/unload_flex.py takes its load command out of the X
// binary). Showing loads it, once. Hiding only hides it: a loaded library stays
// until the app is started again. Main thread only.
void NFBFlexShow(void);
void NFBFlexHide(void);
