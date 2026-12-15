//
//  TimelinesSettingsViewController.m
//  NeoFreeBird
//
//  Created by nyaathea
//

#import "Settings/Pages/TimelinesSettingsViewController.h"
#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/BHTBundle.h"
#import "Headers/TWHeaders.h"
#import "Settings/Pages/KemoFilterListViewController.h"
#import "Settings/ModernSettingsCells.h"
#import "Core/BHTFilterRules.h"

extern void applyHideCustomTimelinesSetting(void);

static char kRefreshSoundPickerPurposeKey;
static NSString* const kCustomRefreshPullSound = @"custom_refresh_pull_sound";
static NSString* const kCustomRefreshPopSound = @"custom_refresh_pop_sound";

@interface TimelinesSettingsViewController () <UIDocumentPickerDelegate>
@end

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

#pragma mark - Filter pause (7.3.224)

- (NSString*)text:(NSString*)key {
    return [[BHTBundle sharedBundle] localizedStringForKey:key];
}

- (NSString*)filterSnoozeSubtitle {
    NSDate* until = [BHTFilterRules snoozedUntil];
    if (!until) {
        return [self text:@"KEMO_FILTER_SNOOZE_OFF"];
    }
    long minutes = (long)MAX(1, ceil(until.timeIntervalSinceNow / 60));
    return [NSString stringWithFormat:[self text:@"KEMO_FILTER_SNOOZE_ON"], minutes];
}

- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath {
    UITableViewCell* cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    NSDictionary* entry = indexPath.row < (NSInteger)self.visibleToggles.count ? self.visibleToggles[indexPath.row] : nil;
    if ([entry[@"key"] isEqualToString:@"kemo_filter_snooze"] &&
        [cell isKindOfClass:[ModernSettingsCompactButtonCell class]]) {
        [(ModernSettingsCompactButtonCell*)cell configureWithTitle:[self text:@"KEMO_FILTER_SNOOZE_TITLE"]
                                                          subtitle:[self filterSnoozeSubtitle]];
    }
    return cell;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

// Pauses the whole custom filter for a while, without touching its lists.
- (void)toggleFilterSnooze:(NSDictionary*)sender {
    UIAlertController* sheet =
        [UIAlertController alertControllerWithTitle:[self text:@"KEMO_FILTER_SNOOZE_TITLE"]
                                            message:[self text:@"KEMO_FILTER_SNOOZE_MESSAGE"]
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    __weak TimelinesSettingsViewController* weakSelf = self;
    if ([BHTFilterRules isSnoozed]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[self text:@"KEMO_FILTER_SNOOZE_END"]
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(UIAlertAction* action) {
                                                    [BHTFilterRules endSnooze];
                                                    [weakSelf.tableView reloadData];
                                                }]];
    }
    NSArray<NSArray*>* choices = @[
        @[ @"KEMO_FILTER_SNOOZE_10M", @(10 * 60) ],
        @[ @"KEMO_FILTER_SNOOZE_30M", @(30 * 60) ],
        @[ @"KEMO_FILTER_SNOOZE_1H", @(60 * 60) ],
    ];
    for (NSArray* choice in choices) {
        NSTimeInterval seconds = [choice[1] doubleValue];
        [sheet addAction:[UIAlertAction actionWithTitle:[self text:choice[0]]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction* action) {
                                                    [BHTFilterRules snoozeForDuration:seconds];
                                                    [weakSelf.tableView reloadData];
                                                }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:[self text:@"CANCEL_ACTION_LABEL"]
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    UIPopoverPresentationController* popover = sheet.popoverPresentationController;
    if (popover) {
        popover.sourceView = self.view;
        popover.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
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

- (void)showRefreshSoundImportError:(NSString*)message {
    UIAlertController* alert = [UIAlertController
        alertControllerWithTitle:[[BHTBundle sharedBundle]
                                     localizedStringForKey:@"CUSTOM_REFRESH_SOUND_FAILED_TITLE"]
                         message:message
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:[[BHTBundle sharedBundle]
                                                        localizedStringForKey:@"OK_ACTION_LABEL"]
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)importRefreshSoundWithPurpose:(NSString*)purpose {
    UIDocumentPickerViewController* picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeAudio]
                            asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    objc_setAssociatedObject(picker, &kRefreshSoundPickerPurposeKey, purpose,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)importRefreshPullSound:(NSDictionary*)sender {
    [self importRefreshSoundWithPurpose:kCustomRefreshPullSound];
}

- (void)importRefreshPopSound:(NSDictionary*)sender {
    [self importRefreshSoundWithPurpose:kCustomRefreshPopSound];
}

- (void)applyRefreshSoundFromURL:(NSURL*)url purpose:(NSString*)purpose {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    @try {
        NSError* error = nil;
        AVAudioPlayer* player = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&error];
        if (!player) {
            [self showRefreshSoundImportError:error.localizedDescription];
            return;
        }
        if (player.duration > 1.5) {
            [self showRefreshSoundImportError:[[BHTBundle sharedBundle]
                                                  localizedStringForKey:@"CUSTOM_REFRESH_SOUND_TOO_LONG"]];
            return;
        }

        NSString* directoryPath = [NSSearchPathForDirectoriesInDomains(
            NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
        // Separate directories keep pull, pop and send files with the same name independent.
        NSURL* directoryURL = [[[NSURL fileURLWithPath:directoryPath isDirectory:YES]
            URLByAppendingPathComponent:@"NeoFreeBird"
                            isDirectory:YES]
            URLByAppendingPathComponent:purpose
                            isDirectory:YES];
        NSFileManager* fileManager = [NSFileManager defaultManager];
        if (![fileManager createDirectoryAtURL:directoryURL
                   withIntermediateDirectories:YES
                                    attributes:nil
                                         error:&error]) {
            [self showRefreshSoundImportError:error.localizedDescription];
            return;
        }

        // Copy to a fresh path so a failed import leaves the current sound intact.
        NSString* fileName = NSUUID.UUID.UUIDString;
        if (url.pathExtension.length > 0) {
            fileName = [fileName stringByAppendingPathExtension:url.pathExtension.lowercaseString];
        }
        NSURL* destinationURL = [directoryURL URLByAppendingPathComponent:fileName];
        if (![fileManager copyItemAtURL:url toURL:destinationURL error:&error]) {
            [fileManager removeItemAtURL:destinationURL error:nil];
            [self showRefreshSoundImportError:error.localizedDescription];
            return;
        }

        NSString* pathKey = [purpose stringByAppendingString:@"_path"];
        NSString* nameKey = [purpose stringByAppendingString:@"_name"];
        NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
        NSString* previousPath = [defaults stringForKey:pathKey];
        [defaults setObject:destinationURL.path forKey:pathKey];
        [defaults setObject:url.lastPathComponent forKey:nameKey];
        [defaults synchronize];
        if ([previousPath.stringByDeletingLastPathComponent isEqualToString:directoryURL.path]) {
            [fileManager removeItemAtPath:previousPath error:nil];
        }
        [self.tableView reloadData];
    } @finally {
        if (scoped) {
            [url stopAccessingSecurityScopedResource];
        }
    }
}

- (void)documentPicker:(UIDocumentPickerViewController*)controller
    didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls {
    NSString* purpose = objc_getAssociatedObject(controller, &kRefreshSoundPickerPurposeKey);
    if (([purpose isEqualToString:kCustomRefreshPullSound] ||
         [purpose isEqualToString:kCustomRefreshPopSound]) &&
        urls.firstObject != nil) {
        [self applyRefreshSoundFromURL:urls.firstObject purpose:purpose];
    }
}

@end
