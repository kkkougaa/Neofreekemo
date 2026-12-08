//
//  NFBStorage.h
//  NeoFreeBird
//
//  7.3.185: what the tweak leaves on disk. X's storage screen counts
//  everything it does not know as "Other", and its "clear all" never touches
//  our files, so they are cleaned here and measured for the shake dump.
//

#import <Foundation/Foundation.h>

// Removes, in the background, files of ours that nothing needs any more:
// downloads and shares copied into tmp more than an hour ago, and clicker
// files no list entry points to. Safe to call more than once.
void NFBStorageCleanUp(void);

// Sizes of the app container's folders, biggest first (for the dump).
NSString* NFBStorageText(void);
