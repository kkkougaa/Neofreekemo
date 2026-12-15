//
//  KemoFilterListViewController.m
//  NeoFreeBird
//

#import "Settings/Pages/KemoFilterListViewController.h"
#import "Core/BHTBundle.h"
#import "Core/BHTFilterRules.h"

@interface KemoFilterListViewController ()
@property (nonatomic) KemoFilterListKind kind;
@property (nonatomic, strong) NSMutableArray<NSString*>* entries;
@end

@implementation KemoFilterListViewController

- (instancetype)initWithKind:(KemoFilterListKind)kind {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _kind = kind;
    }
    return self;
}

- (NSString*)localized:(NSString*)key {
    return [[BHTBundle sharedBundle] localizedStringForKey:key];
}

- (NSString*)titleKey {
    switch (self.kind) {
        case KemoFilterListKindPatterns:
            return @"KEMO_FILTER_PATTERNS_TITLE";
        case KemoFilterListKindUsers:
            return @"KEMO_FILTER_USERS_TITLE";
        case KemoFilterListKindKeywords:
        default:
            return @"KEMO_FILTER_KEYWORDS_TITLE";
    }
}

- (NSArray<NSString*>*)storedEntries {
    switch (self.kind) {
        case KemoFilterListKindPatterns:
            return [BHTFilterRules patterns];
        case KemoFilterListKindUsers:
            [BHTFilterRules removeExpiredUsers];
            return [BHTFilterRules users];
        case KemoFilterListKindKeywords:
        default:
            // Keywords whose time is up leave the list here, so the page
            // shows only the ones still hiding posts.
            [BHTFilterRules removeExpiredKeywords];
            return [BHTFilterRules keywords];
    }
}

- (void)save {
    switch (self.kind) {
        case KemoFilterListKindPatterns:
            [BHTFilterRules setPatterns:[self.entries copy]];
            break;
        case KemoFilterListKindUsers:
            [BHTFilterRules setUsers:[self.entries copy]];
            break;
        case KemoFilterListKindKeywords:
        default:
            [BHTFilterRules setKeywords:[self.entries copy]];
            break;
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [self localized:[self titleKey]];
    self.entries = [[self storedEntries] mutableCopy];

    __weak KemoFilterListViewController* weakSelf = self;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                      primaryAction:[UIAction actionWithHandler:^(UIAction* action) {
                          [weakSelf promptForEntry];
                      }]];
}

- (void)promptForEntry {
    UIAlertController* alert =
        [UIAlertController alertControllerWithTitle:[self localized:@"KEMO_FILTER_ADD_TITLE"]
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField* field) {
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:[self localized:@"CANCEL_ACTION_LABEL"]
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    __weak KemoFilterListViewController* weakSelf = self;
    __weak UIAlertController* weakAlert = alert;
    [alert addAction:[UIAlertAction
                         actionWithTitle:[self localized:@"OK_ACTION_LABEL"]
                                   style:UIAlertActionStyleDefault
                                 handler:^(UIAlertAction* action) {
                                     NSString* entry = [weakAlert.textFields.firstObject.text
                                         stringByTrimmingCharactersInSet:
                                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                                     KemoFilterListViewController* strongSelf = weakSelf;
                                     if (entry.length == 0 ||
                                         [strongSelf.entries containsObject:entry]) {
                                         return;
                                     }
                                     if (strongSelf.kind == KemoFilterListKindPatterns &&
                                         ![NSRegularExpression
                                             regularExpressionWithPattern:entry
                                                                  options:0
                                                                    error:nil]) {
                                         [strongSelf showInvalidPatternAlert];
                                         return;
                                     }
                                     if (strongSelf.kind == KemoFilterListKindUsers &&
                                         [entry hasPrefix:@"@"]) {
                                         entry = [entry substringFromIndex:1];
                                         if (entry.length == 0 ||
                                             [strongSelf.entries containsObject:entry]) {
                                             return;
                                         }
                                     }
                                     [strongSelf.entries addObject:entry];
                                     [strongSelf save];
                                     [strongSelf.tableView reloadData];
                                     if (strongSelf.kind != KemoFilterListKindPatterns) {
                                         [strongSelf promptDurationForKeyword:entry sourceRow:nil];
                                     }
                                 }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Temporary keywords

// How long a keyword hides posts. "Until removed" is the default (a cancel
// keeps whatever the keyword had), so the sheet never takes a keyword away.
- (void)promptDurationForKeyword:(NSString*)keyword sourceRow:(NSIndexPath*)indexPath {
    UIAlertController* sheet =
        [UIAlertController alertControllerWithTitle:[self localized:@"KEMO_FILTER_DURATION_TITLE"]
                                            message:keyword
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSArray*>* choices = @[
        @[ @"KEMO_FILTER_DURATION_HOUR", @(60 * 60) ],
        @[ @"KEMO_FILTER_DURATION_DAY", @(24 * 60 * 60) ],
        @[ @"KEMO_FILTER_DURATION_WEEK", @(7 * 24 * 60 * 60) ],
        @[ @"KEMO_FILTER_DURATION_MONTH", @(30 * 24 * 60 * 60) ],
        @[ @"KEMO_FILTER_DURATION_FOREVER", @0 ],
    ];
    __weak KemoFilterListViewController* weakSelf = self;
    for (NSArray* choice in choices) {
        NSTimeInterval seconds = [choice[1] doubleValue];
        [sheet addAction:[UIAlertAction actionWithTitle:[self localized:choice[0]]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction* action) {
                                                    NSDate* expiry = seconds > 0 ? [NSDate dateWithTimeIntervalSinceNow:seconds] : nil;
                                                    if (weakSelf.kind == KemoFilterListKindUsers) {
                                                        [BHTFilterRules setExpiry:expiry forUser:keyword];
                                                    } else {
                                                        [BHTFilterRules setExpiry:expiry forKeyword:keyword];
                                                    }
                                                    [weakSelf.tableView reloadData];
                                                }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:[self localized:@"CANCEL_ACTION_LABEL"]
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    UIPopoverPresentationController* popover = sheet.popoverPresentationController;
    if (popover) {
        UITableViewCell* cell = indexPath ? [self.tableView cellForRowAtIndexPath:indexPath] : nil;
        if (cell) {
            popover.sourceView = cell;
            popover.sourceRect = cell.bounds;
        } else {
            popover.barButtonItem = self.navigationItem.rightBarButtonItem;
        }
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

// "3시간 남음" for a temporary keyword or user, nil for one that stays.
- (NSString*)remainingTextForKeyword:(NSString*)keyword {
    NSDate* expiry = self.kind == KemoFilterListKindUsers ? [BHTFilterRules expiryForUser:keyword]
                                                          : [BHTFilterRules expiryForKeyword:keyword];
    if (!expiry) {
        return nil;
    }
    NSTimeInterval left = MAX(0, expiry.timeIntervalSinceNow);
    if (left >= 24 * 60 * 60) {
        return [NSString stringWithFormat:[self localized:@"KEMO_FILTER_REMAINING_DAYS"], (long)ceil(left / (24 * 60 * 60))];
    }
    if (left >= 60 * 60) {
        return [NSString stringWithFormat:[self localized:@"KEMO_FILTER_REMAINING_HOURS"], (long)ceil(left / (60 * 60))];
    }
    return [NSString stringWithFormat:[self localized:@"KEMO_FILTER_REMAINING_MINUTES"], (long)MAX(1, ceil(left / 60))];
}

- (void)showInvalidPatternAlert {
    UIAlertController* alert = [UIAlertController
        alertControllerWithTitle:[self localized:@"KEMO_FILTER_INVALID_PATTERN_TITLE"]
                         message:nil
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:[self localized:@"OK_ACTION_LABEL"]
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section {
    return self.entries.count;
}

- (UITableViewCell*)tableView:(UITableView*)tableView
        cellForRowAtIndexPath:(NSIndexPath*)indexPath {
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:@"Entry"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"Entry"];
    }
    NSString* entry = self.entries[indexPath.row];
    cell.textLabel.text = entry;
    cell.detailTextLabel.text =
        self.kind != KemoFilterListKindPatterns ? [self remainingTextForKeyword:entry] : nil;
    cell.selectionStyle =
        self.kind != KemoFilterListKindPatterns ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    return cell;
}

- (NSString*)tableView:(UITableView*)tableView titleForFooterInSection:(NSInteger)section {
    if (self.kind == KemoFilterListKindUsers) {
        return [self localized:@"KEMO_FILTER_USERS_FOOTER"];
    }
    return self.kind == KemoFilterListKindKeywords ? [self localized:@"KEMO_FILTER_KEYWORDS_FOOTER"] : nil;
}

// A tap on a keyword picks a new time for it.
- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.kind == KemoFilterListKindPatterns || indexPath.row >= (NSInteger)self.entries.count) {
        return;
    }
    [self promptDurationForKeyword:self.entries[indexPath.row] sourceRow:indexPath];
}

- (void)tableView:(UITableView*)tableView
    commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
     forRowAtIndexPath:(NSIndexPath*)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) {
        return;
    }
    [self.entries removeObjectAtIndex:indexPath.row];
    [self save];
    [tableView deleteRowsAtIndexPaths:@[ indexPath ]
                     withRowAnimation:UITableViewRowAnimationAutomatic];
}

@end
