//
//  NFBStorage.m
//  NeoFreeBird
//

#import "Core/NFBStorage.h"

static NSString* gLastCleanUp = @"not run yet";

static unsigned long long SizeOf(NSURL* url, NSUInteger* files) {
    NSNumber* isDirectory = nil;
    [url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
    NSArray* keys = @[ NSURLTotalFileAllocatedSizeKey, NSURLFileAllocatedSizeKey, NSURLIsRegularFileKey ];
    if (!isDirectory.boolValue) {
        NSDictionary* values = [url resourceValuesForKeys:keys error:nil];
        NSNumber* size = values[NSURLTotalFileAllocatedSizeKey] ?: values[NSURLFileAllocatedSizeKey];
        if (files) (*files)++;
        return size.unsignedLongLongValue;
    }
    unsigned long long total = 0;
    NSDirectoryEnumerator* walk = [[NSFileManager defaultManager] enumeratorAtURL:url
                                                       includingPropertiesForKeys:keys
                                                                          options:0
                                                                     errorHandler:nil];
    NSUInteger seen = 0;
    for (NSURL* item in walk) {
        if (++seen > 300000) break;
        NSDictionary* values = [item resourceValuesForKeys:keys error:nil];
        if (![values[NSURLIsRegularFileKey] boolValue]) continue;
        NSNumber* size = values[NSURLTotalFileAllocatedSizeKey] ?: values[NSURLFileAllocatedSizeKey];
        total += size.unsignedLongLongValue;
        if (files) (*files)++;
    }
    return total;
}

static NSString* Megabytes(unsigned long long bytes) {
    return [NSString stringWithFormat:@"%.1fMB", bytes / 1048576.0];
}

// Names we give files in tmp: a UUID, with an extension or not.
static BOOL OursInTmp(NSString* name) {
    if ([name isEqualToString:@"nfb_clicker_preview.mp3"]) return YES;
    NSString* stem = name.stringByDeletingPathExtension;
    return [[NSUUID alloc] initWithUUIDString:stem] != nil;
}

static NSDate* ModifiedAt(NSURL* url) {
    NSDate* date = nil;
    [url getResourceValue:&date forKey:NSURLContentModificationDateKey error:nil];
    return date;
}

void NFBStorageCleanUp(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                       NSFileManager* fm = [NSFileManager defaultManager];
                       NSDate* hourAgo = [NSDate dateWithTimeIntervalSinceNow:-3600];
                       NSUInteger removed = 0;
                       unsigned long long freed = 0;

                       NSURL* tmp = [NSURL fileURLWithPath:NSTemporaryDirectory()];
                       for (NSURL* item in [fm contentsOfDirectoryAtURL:tmp
                                             includingPropertiesForKeys:@[ NSURLContentModificationDateKey ]
                                                                options:0
                                                                  error:nil]) {
                           if (!OursInTmp(item.lastPathComponent)) continue;
                           NSDate* modified = ModifiedAt(item);
                           if (modified && [modified compare:hourAgo] != NSOrderedAscending) continue;
                           unsigned long long size = SizeOf(item, NULL);
                           if ([fm removeItemAtURL:item error:nil]) {
                               removed++;
                               freed += size;
                           }
                       }

                       // Clicker characters: a file no entry of the list points to
                       // (the list was reset, or an import stopped halfway).
                       NSURL* support = [fm URLsForDirectory:NSApplicationSupportDirectory
                                                   inDomains:NSUserDomainMask].firstObject;
                       NSURL* clicker = [support URLByAppendingPathComponent:@"NFBClicker" isDirectory:YES];
                       NSMutableSet* kept = [NSMutableSet set];
                       for (id entry in [[NSUserDefaults standardUserDefaults] arrayForKey:@"kemo_clicker_chars"]) {
                           if ([entry isKindOfClass:[NSDictionary class]] && [entry[@"id"] isKindOfClass:[NSString class]]) {
                               [kept addObject:[entry[@"id"] stringByAppendingPathExtension:@"cvclk"]];
                           }
                       }
                       for (NSURL* item in [fm contentsOfDirectoryAtURL:clicker
                                             includingPropertiesForKeys:@[ NSURLContentModificationDateKey ]
                                                                options:0
                                                                  error:nil]) {
                           if ([kept containsObject:item.lastPathComponent]) continue;
                           NSDate* modified = ModifiedAt(item);
                           if (modified && [modified compare:hourAgo] != NSOrderedAscending) continue;
                           unsigned long long size = SizeOf(item, NULL);
                           if ([fm removeItemAtURL:item error:nil]) {
                               removed++;
                               freed += size;
                           }
                       }
                       NSString* note = [NSString stringWithFormat:@"%@: removed %lu item(s), %@",
                                                                   [NSDate date], (unsigned long)removed, Megabytes(freed)];
                       dispatch_async(dispatch_get_main_queue(), ^{
                           gLastCleanUp = note;
                       });
                   });
}

NSString* NFBStorageText(void) {
    NSMutableString* out = [NSMutableString string];
    [out appendFormat:@"last clean-up: %@\n", gLastCleanUp];
    NSURL* home = [NSURL fileURLWithPath:NSHomeDirectory()];
    // The container's folders and, one level down, Library's and those of
    // Documents, Caches and Application Support: what "Other" is made of.
    NSMutableArray<NSURL*>* places = [NSMutableArray array];
    NSFileManager* fm = [NSFileManager defaultManager];
    NSArray* deeper = @[ @"Documents", @"Library", @"Library/Caches", @"Library/Application Support", @"tmp" ];
    for (NSString* path in deeper) {
        NSURL* folder = [home URLByAppendingPathComponent:path];
        for (NSURL* item in [fm contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil]) {
            NSString* relative = [path stringByAppendingPathComponent:item.lastPathComponent];
            if ([deeper containsObject:relative]) continue;
            [places addObject:item];
        }
    }
    NSMutableArray<NSDictionary*>* rows = [NSMutableArray array];
    unsigned long long total = 0;
    for (NSURL* place in places) {
        NSUInteger files = 0;
        unsigned long long size = SizeOf(place, &files);
        total += size;
        NSString* name = [place.path stringByReplacingOccurrencesOfString:[home.path stringByAppendingString:@"/"]
                                                               withString:@""];
        [rows addObject:@{@"name" : name, @"size" : @(size), @"files" : @(files)}];
    }
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
        return [b[@"size"] compare:a[@"size"]];
    }];
    [out appendFormat:@"container total: %@\n", Megabytes(total)];
    NSUInteger shown = 0;
    for (NSDictionary* row in rows) {
        if (++shown > 25) break;
        [out appendFormat:@"%@  %@ (%@ files)\n", Megabytes([row[@"size"] unsignedLongLongValue]), row[@"name"], row[@"files"]];
    }
    return out;
}
