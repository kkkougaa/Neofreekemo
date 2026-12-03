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
            return [BHTFilterRules users];
        case KemoFilterListKindKeywords:
        default:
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
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Entry"];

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
                                 }]];
    [self presentViewController:alert animated:YES completion:nil];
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
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:@"Entry"
                                                            forIndexPath:indexPath];
    cell.textLabel.text = self.entries[indexPath.row];
    return cell;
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
