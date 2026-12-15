//
//  ModernSettingsPageViewController.m
//  NeoFreeBird
//
//  Created by nyaathea
//

#import "Settings/ModernSettingsPageViewController.h"
#import "Core/BHTBundle.h"
#import "Core/BHTManager.h"
#import "Core/BHTSettings.h"
#import "Headers/TWHeaders.h"
#import "Settings/ModernSettingsCells.h"
#import "ThemeColor/Palette.h"

@interface ModernSettingsPageViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSString* registryPageKey;
@property (nonatomic, strong) UISearchController* settingsSearchController;
@property (nonatomic, copy) NSString* searchText;
@end

@implementation ModernSettingsPageViewController

#pragma mark - Lifecycle

- (instancetype)initWithAccount:(TFNTwitterAccount*)account {
    return [self initWithAccount:account pageKey:nil];
}

- (instancetype)initWithAccount:(TFNTwitterAccount*)account pageKey:(NSString*)pageKey {
    if ((self = [super init])) {
        self.account = account;
        self.registryPageKey = pageKey;
        [self buildSettingsList];
        [self updateVisibleToggles];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self setupNav];
    [self setupTable];
    [self setupSearch];
}

#pragma mark - Page Registry

- (NSString*)pageKey {
    return self.registryPageKey;
}

- (NSString*)pageTitleKey {
    return [BHTSettings titleKeyForPage:[self pageKey]];
}

- (NSString*)pageSubtitleKey {
    return [BHTSettings subtitleKeyForPage:[self pageKey]];
}

- (void)buildSettingsList {
    self.toggles = [BHTSettings settingsForPage:[self pageKey]];
}

#pragma mark - Setup

- (void)setupNav {
    NSString* title = [[BHTBundle sharedBundle] localizedStringForKey:[self pageTitleKey]];
    if (self.account) {
        self.navigationItem.titleView =
            [objc_getClass("TFNTitleView") titleViewWithTitle:title
                                                     subtitle:self.account.displayUsername];
    } else {
        self.title = title;
    }
}

- (void)setupTable {
    self.view.backgroundColor = [Palette currentBackgroundColor];
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleGrouped];
    self.tableView.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [Palette currentBackgroundColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.tableView.showsHorizontalScrollIndicator = NO;
    self.tableView.estimatedRowHeight = 80;
    [self.tableView registerClass:[ModernSettingsToggleCell class]
           forCellReuseIdentifier:@"ToggleCell"];
    [self.tableView registerClass:[ModernSettingsTableViewCell class]
           forCellReuseIdentifier:@"ButtonCell"];
    [self.tableView registerClass:[ModernSettingsCompactButtonCell class]
           forCellReuseIdentifier:@"CompactButtonCell"];
    [self.tableView registerClass:[ModernSettingsSliderCell class]
           forCellReuseIdentifier:@"SliderCell"];
    [self.view addSubview:self.tableView];
}

#pragma mark - Settings Search

// One search field over every page of the registry: with a query in it the
// table shows matching rows from all pages, not just this one, so a setting
// can be flipped where it was found. Switch and slider rows write by their
// preference key, so they work from the results as they do on their own page;
// button rows run their action only when this controller implements it.
- (void)setupSearch {
    UISearchController* search =
        [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = [[BHTBundle sharedBundle]
        localizedStringForKey:@"SETTINGS_SEARCH_PLACEHOLDER"];
    self.navigationItem.searchController = search;
    self.definesPresentationContext = YES;
    self.settingsSearchController = search;
}

- (BOOL)isSearching {
    return self.searchText.length > 0;
}

- (void)applySearchText:(NSString*)query {
    NSString* needle = [query lowercaseString];
    NSMutableArray<NSDictionary*>* matches = [NSMutableArray array];
    for (NSDictionary* entry in [BHTSettings allSettingsEntries]) {
        NSString* key = entry[@"key"];
        if (!key || ![self isEntryAvailable:entry]) {
            continue;
        }
        NSString* title = [self localizedTitleForEntry:entry];
        NSString* detail = [self localizedDetailForKey:key];
        if ([[title lowercaseString] containsString:needle] ||
            [[detail lowercaseString] containsString:needle] ||
            [[key lowercaseString] containsString:needle]) {
            [matches addObject:entry];
        }
    }
    [matches sortUsingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
        return [[self localizedTitleForEntry:a] localizedCaseInsensitiveCompare:
                    [self localizedTitleForEntry:b]];
    }];
    self.visibleToggles = [matches copy];
}

- (void)updateSearchResultsForSearchController:(UISearchController*)searchController {
    NSString* query = [searchController.searchBar.text
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([query isEqualToString:self.searchText ?: @""]) {
        return;
    }
    self.searchText = query;
    if ([self isSearching]) {
        [self applySearchText:query];
    } else {
        [self updateVisibleToggles];
    }
    [self.tableView reloadData];
}

#pragma mark - Visible Toggles

// Rows this device can't use are left out entirely, whatever their parent says.
- (BOOL)isEntryAvailable:(NSDictionary*)entry {
    return ![entry[@"requiresVerticalBar"] boolValue] || [BHTManager deviceHasVerticalBar];
}

// A row shows only while every parent up its chain is on (7.3.224: a
// grandchild no longer shows under a parent that is off).
- (BOOL)parentChainIsOnForEntry:(NSDictionary*)entry {
    NSString* parentKey = entry[@"parentKey"];
    for (NSUInteger depth = 0; parentKey && depth < 8; depth++) {
        // Fall back to the parent's default, not the child's, when unset.
        if (![BHTSettings boolForKey:parentKey]) {
            return NO;
        }
        parentKey = [BHTSettings settingForKey:parentKey][@"parentKey"];
    }
    return YES;
}

- (void)updateVisibleToggles {
    NSMutableArray* visible = [NSMutableArray array];
    for (NSDictionary* toggleData in self.toggles) {
        if (![self isEntryAvailable:toggleData]) {
            continue;
        }
        if ([self parentChainIsOnForEntry:toggleData]) {
            [visible addObject:toggleData];
        }
    }
    self.visibleToggles = [visible copy];
}

#pragma mark - Requirements

// "requires" in the registry: other settings (often on another page) that must
// be on for this one to do anything. A required setting's own parents count.
- (NSArray<NSString*>*)unmetRequirementsForEntry:(NSDictionary*)entry {
    NSArray* required = entry[@"requires"];
    if (![required isKindOfClass:[NSArray class]] || required.count == 0) {
        return @[];
    }
    NSMutableOrderedSet<NSString*>* unmet = [NSMutableOrderedSet orderedSet];
    for (NSString* key in required) {
        NSMutableArray<NSString*>* chain = [NSMutableArray array];
        NSString* current = key;
        for (NSUInteger depth = 0; current && depth < 8; depth++) {
            [chain insertObject:current atIndex:0];
            current = [BHTSettings settingForKey:current][@"parentKey"];
        }
        for (NSString* chainKey in chain) {
            if (![BHTSettings boolForKey:chainKey]) {
                [unmet addObject:chainKey];
            }
        }
    }
    return unmet.array;
}

// "헤더 말풍선 › 스포티파이 알림" for a required key.
- (NSString*)requirementNameForKey:(NSString*)key {
    NSDictionary* entry = [BHTSettings settingForKey:key];
    if (!entry) {
        return key;
    }
    NSString* name = [self localizedTitleForEntry:entry];
    NSString* parentKey = entry[@"parentKey"];
    NSDictionary* parent = parentKey ? [BHTSettings settingForKey:parentKey] : nil;
    if (parent) {
        name = [NSString stringWithFormat:@"%@ › %@", [self localizedTitleForEntry:parent], name];
    }
    return name;
}

- (NSString*)requirementNoteForEntry:(NSDictionary*)entry {
    NSArray<NSString*>* unmet = [self unmetRequirementsForEntry:entry];
    if (unmet.count == 0) {
        return nil;
    }
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (NSString* key in unmet) {
        [names addObject:[self requirementNameForKey:key]];
    }
    NSString* format = [[BHTBundle sharedBundle] localizedStringForKey:@"SETTINGS_REQUIRES_NOTE"];
    return [NSString stringWithFormat:format, [names componentsJoinedByString:@", "]];
}

// Offers to turn on what this row needs, from the row itself.
- (void)offerRequirementsForEntry:(NSDictionary*)entry {
    NSArray<NSString*>* unmet = [self unmetRequirementsForEntry:entry];
    if (unmet.count == 0) {
        return;
    }
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (NSString* key in unmet) {
        [names addObject:[NSString stringWithFormat:@"• %@", [self requirementNameForKey:key]]];
    }
    BHTBundle* bundle = [BHTBundle sharedBundle];
    UIAlertController* alert = [UIAlertController
        alertControllerWithTitle:[bundle localizedStringForKey:@"SETTINGS_REQUIRES_ALERT_TITLE"]
                         message:[names componentsJoinedByString:@"\n"]
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:[bundle localizedStringForKey:@"SETTINGS_REQUIRES_LATER"]
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    __weak ModernSettingsPageViewController* weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:[bundle localizedStringForKey:@"SETTINGS_REQUIRES_TURN_ON"]
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction* action) {
                                                NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
                                                for (NSString* key in unmet) {
                                                    [defaults setBool:YES forKey:key];
                                                }
                                                ModernSettingsPageViewController* strongSelf = weakSelf;
                                                if (!strongSelf) return;
                                                if ([strongSelf isSearching]) {
                                                    [strongSelf applySearchText:strongSelf.searchText];
                                                } else {
                                                    [strongSelf updateVisibleToggles];
                                                }
                                                [strongSelf.tableView reloadData];
                                            }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section {
    return self.visibleToggles.count;
}

// Title key defaults to KEY_TITLE; an explicit titleKey takes precedence.
- (NSString*)localizedTitleForEntry:(NSDictionary*)entry {
    NSString* titleKey = entry[@"titleKey"];
    if (!titleKey) {
        titleKey = [NSString stringWithFormat:@"%@_TITLE", [entry[@"key"] uppercaseString]];
    }
    return [[BHTBundle sharedBundle] localizedStringForKey:titleKey];
}

// The bundle returns the key itself when no string exists, which counts as no detail.
- (NSString*)localizedDetailForKey:(NSString*)key {
    NSString* detailKey = [NSString stringWithFormat:@"%@_DETAIL", [key uppercaseString]];
    NSString* detail = [[BHTBundle sharedBundle] localizedStringForKey:detailKey];
    return [detail isEqualToString:detailKey] ? @"" : detail;
}

// Localized at render time; the registry can't call localizedStringForKey
// without re-entering the settings lookup.
- (NSString*)defaultSubtitleForEntry:(NSDictionary*)entry {
    NSString* subtitleDefaultKey = entry[@"subtitleDefaultKey"];
    if (subtitleDefaultKey) {
        return [[BHTBundle sharedBundle] localizedStringForKey:subtitleDefaultKey];
    }
    return entry[@"subtitleDefault"];
}

- (UITableViewCell*)tableView:(UITableView*)tableView
        cellForRowAtIndexPath:(NSIndexPath*)indexPath {
    NSDictionary* toggleData = self.visibleToggles[indexPath.row];
    NSString* type = toggleData[@"type"];
    if ([type isEqualToString:@"slider"]) {
        ModernSettingsSliderCell* cell =
            [tableView dequeueReusableCellWithIdentifier:@"SliderCell" forIndexPath:indexPath];
        NSString* key = toggleData[@"key"];
        cell.unit = toggleData[@"unit"];
        [cell configureWithTitle:[self localizedTitleForEntry:toggleData]
                         minimum:[toggleData[@"min"] floatValue]
                         maximum:[toggleData[@"max"] floatValue]
                           value:(float)[BHTSettings integerForKey:key]];
        objc_setAssociatedObject(cell.slider, @"prefKey", key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cell.slider removeTarget:self action:NULL forControlEvents:UIControlEventAllEvents];
        [cell.slider addTarget:self
                        action:@selector(sliderChanged:)
              forControlEvents:UIControlEventValueChanged];
        return cell;
    }
    if ([type isEqualToString:@"compactButton"]) {
        ModernSettingsCompactButtonCell* cell =
            [tableView dequeueReusableCellWithIdentifier:@"CompactButtonCell"
                                            forIndexPath:indexPath];
        NSString* title = [self localizedTitleForEntry:toggleData];
        NSString* subtitle = @"";
        NSString* prefKey = toggleData[@"prefKeyForSubtitle"];
        if (prefKey) {
            NSString* defaultSubtitle = [self defaultSubtitleForEntry:toggleData];
            subtitle = [[NSUserDefaults standardUserDefaults] objectForKey:prefKey] ?: defaultSubtitle;
            if ([toggleData[@"isSecure"] boolValue] && subtitle.length > 0 &&
                ![subtitle isEqualToString:defaultSubtitle]) {
                subtitle = @"••••••••••••••••";
            }
        }
        [cell configureWithTitle:title subtitle:subtitle];
        return cell;
    } else if ([type isEqualToString:@"button"]) {
        ModernSettingsTableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:@"ButtonCell"
                                                                            forIndexPath:indexPath];
        NSString* title = [self localizedTitleForEntry:toggleData];
        NSString* subtitle = @"";
        NSString* prefKey = toggleData[@"prefKeyForSubtitle"];
        if (prefKey) {
            NSString* defaultSubtitle = [self defaultSubtitleForEntry:toggleData];
            subtitle = [[NSUserDefaults standardUserDefaults] objectForKey:prefKey] ?: defaultSubtitle;
            if ([toggleData[@"isSecure"] boolValue] && subtitle.length > 0 &&
                ![subtitle isEqualToString:defaultSubtitle]) {
                subtitle = @"••••••••••••••••";
            }
        }
        NSString* iconName = toggleData[@"icon"];
        [cell configureWithTitle:title subtitle:subtitle iconName:iconName];
        cell.lastInSection =
            indexPath.row == [tableView numberOfRowsInSection:indexPath.section] - 1;
        return cell;
    } else {
        ModernSettingsToggleCell* cell = [tableView dequeueReusableCellWithIdentifier:@"ToggleCell"
                                                                         forIndexPath:indexPath];
        NSString* key = toggleData[@"key"];
        NSString* title = [self localizedTitleForEntry:toggleData];
        NSString* subtitle = [self localizedDetailForKey:key];
        NSString* note = [self requirementNoteForEntry:toggleData];
        if (note) {
            subtitle = subtitle.length > 0 ? [NSString stringWithFormat:@"%@\n%@", subtitle, note] : note;
        }
        [cell configureWithTitle:title subtitle:subtitle];
        BOOL isEnabled = [[[NSUserDefaults standardUserDefaults] objectForKey:key]
                              ?: toggleData[@"default"] boolValue];
        cell.toggleSwitch.on = isEnabled;
        objc_setAssociatedObject(cell.toggleSwitch, @"prefKey", key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cell addTarget:self
                      action:@selector(switchChanged:)
            forControlEvents:UIControlEventValueChanged];
        return cell;
    }
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary* data = self.visibleToggles[indexPath.row];
    if ([self unmetRequirementsForEntry:data].count > 0 &&
        ![data[@"type"] isEqualToString:@"button"] &&
        ![data[@"type"] isEqualToString:@"compactButton"]) {
        [self offerRequirementsForEntry:data];
        return;
    }
    if ([data[@"type"] isEqualToString:@"button"] ||
        [data[@"type"] isEqualToString:@"compactButton"]) {
        NSString* actionName = data[@"action"];
        if (actionName) {
            SEL action = NSSelectorFromString(actionName);
            if ([self respondsToSelector:action]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [self performSelector:action
                           withObject:data];
#pragma clang diagnostic pop
            }
        }
    }
}

- (UIView*)tableView:(UITableView*)tableView viewForHeaderInSection:(NSInteger)section {
    UIView* header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.frame.size.width, 0)];
    UILabel* label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = [[BHTBundle sharedBundle] localizedStringForKey:[self pageSubtitleKey]];
    label.numberOfLines = 0;
    id fontGroup = [BHTManager sharedFontGroup];
    label.font = [fontGroup performSelector:@selector(subtext2Font)];
    Class TAEColorSettingsCls = objc_getClass("TAEColorSettings");
    id settings = [TAEColorSettingsCls sharedSettings];
    id colorPalette = [[settings currentColorPalette] colorPalette];
    UIColor* subtitleColor = [colorPalette performSelector:@selector(tabBarItemColor)];
    label.textColor = subtitleColor;
    [header addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:header.leadingAnchor
                                            constant:20],
        [label.trailingAnchor constraintEqualToAnchor:header.trailingAnchor
                                             constant:-20],
        [label.topAnchor constraintEqualToAnchor:header.topAnchor
                                        constant:8],
        [label.bottomAnchor constraintEqualToAnchor:header.bottomAnchor
                                           constant:-8]
    ]];
    return header;
}

- (CGFloat)tableView:(UITableView*)tableView heightForHeaderInSection:(NSInteger)section {
    return UITableViewAutomaticDimension;
}

#pragma mark - Slider Handling

- (void)sliderChanged:(UISlider*)sender {
    NSString* key = objc_getAssociatedObject(sender, @"prefKey");
    if (!key) {
        return;
    }
    // Whole steps only.
    NSInteger value = lroundf(sender.value);
    sender.value = value;
    [[NSUserDefaults standardUserDefaults] setInteger:value forKey:key];
    UIView* view = sender.superview;
    while (view && ![view isKindOfClass:[ModernSettingsSliderCell class]]) {
        view = view.superview;
    }
    [(ModernSettingsSliderCell*)view updateValueLabel];
}

#pragma mark - Switch Handling

- (void)switchChanged:(UISwitch*)sender {
    NSString* key = objc_getAssociatedObject(sender, @"prefKey");
    if (key) {
        [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:key];
        [self updateAndAnimateChangesForKey:key];
        NSDictionary* entry = [BHTSettings settingForKey:key];
        if (sender.isOn && entry && [self unmetRequirementsForEntry:entry].count > 0) {
            [self offerRequirementsForEntry:entry];
        }
    }
}

- (void)updateAndAnimateChangesForKey:(NSString*)key {
    if ([self isSearching]) {
        // The rows on screen are search results from other pages; the switch
        // has already written its key, so there is nothing to animate here.
        return;
    }
    NSArray<NSDictionary*>* oldVisibleToggles = self.visibleToggles;
    [self updateVisibleToggles];
    NSArray<NSDictionary*>* newVisibleToggles = self.visibleToggles;
    // Both lists are ordered subsets of self.toggles, so rows are matched by
    // identity: whatever left goes, whatever came goes in (any depth).
    NSMutableArray<NSIndexPath*>* deleted = [NSMutableArray array];
    NSMutableArray<NSIndexPath*>* inserted = [NSMutableArray array];
    NSSet* oldSet = [NSSet setWithArray:oldVisibleToggles];
    NSSet* newSet = [NSSet setWithArray:newVisibleToggles];
    [oldVisibleToggles enumerateObjectsUsingBlock:^(NSDictionary* entry, NSUInteger idx, BOOL* stop) {
        if (![newSet containsObject:entry]) {
            [deleted addObject:[NSIndexPath indexPathForRow:idx inSection:0]];
        }
    }];
    [newVisibleToggles enumerateObjectsUsingBlock:^(NSDictionary* entry, NSUInteger idx, BOOL* stop) {
        if (![oldSet containsObject:entry]) {
            [inserted addObject:[NSIndexPath indexPathForRow:idx inSection:0]];
        }
    }];
    if (deleted.count == 0 && inserted.count == 0) {
        // Rows that name a requirement redraw their note; the switched row
        // itself is left alone so its switch animation is not cut.
        NSMutableArray<NSIndexPath*>* noted = [NSMutableArray array];
        [newVisibleToggles enumerateObjectsUsingBlock:^(NSDictionary* entry, NSUInteger idx, BOOL* stop) {
            if ([entry[@"requires"] count] > 0 && ![entry[@"key"] isEqualToString:key]) {
                [noted addObject:[NSIndexPath indexPathForRow:idx inSection:0]];
            }
        }];
        if (noted.count > 0 && newVisibleToggles.count == (NSUInteger)[self.tableView numberOfRowsInSection:0]) {
            [self.tableView reloadRowsAtIndexPaths:noted withRowAnimation:UITableViewRowAnimationNone];
        }
        return;
    }
    if (oldVisibleToggles.count != (NSUInteger)[self.tableView numberOfRowsInSection:0]) {
        [self.tableView reloadData];
        return;
    }
    [self.tableView performBatchUpdates:^{
        [self.tableView deleteRowsAtIndexPaths:deleted withRowAnimation:UITableViewRowAnimationAutomatic];
        [self.tableView insertRowsAtIndexPaths:inserted withRowAnimation:UITableViewRowAnimationAutomatic];
    } completion:nil];
}

@end
