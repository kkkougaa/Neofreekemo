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

// A path inside the container, without the container's own part ("/private"
// comes in front of it when the system resolves the link).
static NSString* Relative(NSURL* url, NSURL* home) {
    NSString* path = url.URLByStandardizingPath.path;
    if ([path hasPrefix:@"/private/"]) path = [path substringFromIndex:8];
    NSString* base = home.URLByStandardizingPath.path;
    if ([base hasPrefix:@"/private/"]) base = [base substringFromIndex:8];
    base = [base stringByAppendingString:@"/"];
    return [path hasPrefix:base] ? [path substringFromIndex:base.length] : path.lastPathComponent;
}

// The biggest files under `folder`: size, days since last change, and path.
static NSString* BiggestFiles(NSURL* folder, NSURL* home, NSUInteger count) {
    NSArray* keys = @[ NSURLTotalFileAllocatedSizeKey, NSURLFileAllocatedSizeKey, NSURLIsRegularFileKey,
                       NSURLContentModificationDateKey ];
    NSMutableArray<NSDictionary*>* found = [NSMutableArray array];
    NSNumber* isDirectory = nil;
    [folder getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
    id<NSFastEnumeration> items = isDirectory.boolValue
                         ? (id)[[NSFileManager defaultManager] enumeratorAtURL:folder
                                                    includingPropertiesForKeys:keys
                                                                       options:0
                                                                  errorHandler:nil]
                         : @[ folder ];
    NSUInteger seen = 0;
    for (NSURL* item in items) {
        if (++seen > 50000) break;
        NSDictionary* values = [item resourceValuesForKeys:keys error:nil];
        if (![values[NSURLIsRegularFileKey] boolValue]) continue;
        NSNumber* size = values[NSURLTotalFileAllocatedSizeKey] ?: values[NSURLFileAllocatedSizeKey];
        [found addObject:@{@"url" : item, @"size" : size ?: @0, @"date" : values[NSURLContentModificationDateKey] ?: [NSDate date]}];
    }
    [found sortUsingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
        return [b[@"size"] compare:a[@"size"]];
    }];
    NSMutableString* out = [NSMutableString string];
    NSUInteger shown = 0;
    for (NSDictionary* file in found) {
        if (++shown > count) break;
        double days = -[file[@"date"] timeIntervalSinceNow] / 86400.0;
        [out appendFormat:@"   %@  %.0fd  %@\n", Megabytes([file[@"size"] unsignedLongLongValue]), days,
                          Relative(file[@"url"], home)];
    }
    return out.length ? out : @"   (no files)\n";
}

static NSString* StorageTextNow(void) {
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
        [rows addObject:@{@"name" : Relative(place, home), @"size" : @(size), @"files" : @(files), @"url" : place}];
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
    // 7.3.192: what is inside the biggest folders (X's own ones are most of
    // "Other"), with each file's age, to tell a cache from what is kept.
    shown = 0;
    for (NSDictionary* row in rows) {
        if (++shown > 5) break;
        [out appendFormat:@"-- in %@:\n%@", row[@"name"], BiggestFiles(row[@"url"], home, 8)];
    }
    return out;
}

// 7.3.198: the walk over the container (up to 50,000 files per folder) ran on
// the main thread inside the shake dump, twice per press: the app froze and
// the dump never reached the clipboard (the user: "덤프 안 떠지는데"). It runs
// in the background now; the dump shows the last result.
static NSString* gStorageCached;
static BOOL gStorageMeasuring;
static CFAbsoluteTime gStorageAt;

NSString* NFBStorageText(void) {
    NSString* cached;
    BOOL start = NO;
    @synchronized([NSFileManager class]) {
        cached = gStorageCached;
        if (!gStorageMeasuring && (!cached || CFAbsoluteTimeGetCurrent() - gStorageAt > 60)) {
            gStorageMeasuring = YES;
            start = YES;
        }
    }
    if (start) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSString* text = nil;
            @try {
                text = StorageTextNow();
            } @catch (NSException* exception) {
                text = [NSString stringWithFormat:@"measuring threw %@: %@\n", exception.name, exception.reason];
            }
            @synchronized([NSFileManager class]) {
                gStorageCached = text;
                gStorageAt = CFAbsoluteTimeGetCurrent();
                gStorageMeasuring = NO;
            }
        });
    }
    if (!cached) return @"(being measured in the background: dump again in a minute)\n";
    return [NSString stringWithFormat:@"(measured %.0fs ago)\n%@", CFAbsoluteTimeGetCurrent() - gStorageAt, cached];
}
