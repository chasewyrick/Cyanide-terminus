//
//  CYSileoViewController.m
//  Cyanide
//

#import "CYSileoViewController.h"
#import "CYSileoStore.h"
#import "CYSileoModels.h"
#import "CYPackageDetailViewController.h"
#import "CYIPAManager.h"
#import "CYIPADetailViewController.h"
#import "CYManagerUI.h"
#import "CYIconBadge.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#pragma mark - Packages of one source

@interface CYSourcePackagesViewController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, strong) CYSileoSource *source;
@property (nonatomic, copy) NSArray<CYSileoPackage *> *packages;
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, strong) UISearchController *searchController;
- (instancetype)initWithSource:(CYSileoSource *)source;
@end

@implementation CYSourcePackagesViewController

- (instancetype)initWithSource:(CYSileoSource *)source
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _source = source;
        _packages = @[];
        _searchText = @"";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = self.source.displayName;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 68.0;

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Search packages";
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = YES;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(storeDidChange:)
                                                 name:CYSileoStoreDidChangeNotification
                                               object:nil];
    [self rebuildPackages];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self rebuildPackages];
    [self.tableView reloadData];
}

- (void)storeDidChange:(NSNotification *)note
{
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isViewLoaded) return;
        [self rebuildPackages];
        [self.tableView reloadData];
    });
}

- (void)rebuildPackages
{
    NSArray<CYSileoPackage *> *sorted =
        [self.source.packages sortedArrayUsingComparator:^NSComparisonResult(CYSileoPackage *a, CYSileoPackage *b) {
            NSComparisonResult r = [a.name localizedCaseInsensitiveCompare:b.name];
            if (r != NSOrderedSame) return r;
            return [a.version compare:b.version options:NSNumericSearch];
        }];
    NSString *query = [self.searchText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    if (query.length == 0) {
        self.packages = sorted;
        return;
    }
    self.packages = [sorted filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CYSileoPackage *pkg, NSDictionary *bindings) {
        (void)bindings;
        NSString *haystack = [[NSString stringWithFormat:@"%@ %@ %@ %@", pkg.name, pkg.identifier, pkg.shortDescription, pkg.author] lowercaseString];
        return [haystack containsString:query];
    }]];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
    self.searchText = searchController.searchBar.text ?: @"";
    [self rebuildPackages];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return (NSInteger)self.packages.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (self.packages.count == 0 && self.source.lastError.length) return self.source.lastError;
    return [NSString stringWithFormat:@"%lu packages · %@", (unsigned long)self.packages.count, self.source.urlString];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.row >= (NSInteger)self.packages.count) return [[UITableViewCell alloc] init];
    CYSileoPackage *pkg = self.packages[(NSUInteger)indexPath.row];
    CYSileoPackage *installed = [CYSileoStore.sharedStore installedPackageForIdentifier:pkg.identifier];
    BOOL hasUpdate = installed != nil && CYSileoCompareVersions(pkg.version, installed.version) == NSOrderedDescending;
    return CYPackageCell(tableView, pkg, installed != nil, hasUpdate);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.packages.count) return;
    CYPackageDetailViewController *detail =
        [[CYPackageDetailViewController alloc] initWithPackage:self.packages[(NSUInteger)indexPath.row]];
    [self.navigationController pushViewController:detail animated:YES];
}

@end

#pragma mark - Manager

typedef NS_ENUM(NSInteger, CYManagerPickerMode) {
    CYManagerPickerModeDeb = 0,
    CYManagerPickerModeIPA = 1,
};

@interface CYSileoViewController () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating, UIDocumentPickerDelegate>
@property (nonatomic, assign) CYManagerSegment segment;
@property (nonatomic, strong) UISegmentedControl *segmentedControl;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, copy) NSArray<CYSileoSource *> *sources;
@property (nonatomic, copy) NSArray<CYSileoPackage *> *allPackages;
@property (nonatomic, copy) NSArray<CYSileoPackage *> *filteredPackages;
@property (nonatomic, copy) NSArray<CYSileoPackage *> *installedPackages;
@property (nonatomic, copy) NSArray<CYIPAItem *> *ipaItems;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *suggestions;
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, assign) CYManagerPickerMode pickerMode;
@end

@implementation CYSileoViewController

- (instancetype)initWithInitialSegment:(CYManagerSegment)segment
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _segment = segment;
        _sources = @[];
        _allPackages = @[];
        _filteredPackages = @[];
        _installedPackages = @[];
        _ipaItems = @[];
        _suggestions = @[];
        _searchText = @"";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Package Manager";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.backButtonTitle = @"Manager";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;

    self.segmentedControl = [[UISegmentedControl alloc] initWithItems:@[@"Packages", @"Sources", @"Installed", @"IPAs"]];
    self.segmentedControl.selectedSegmentIndex = (NSInteger)self.segment;
    self.segmentedControl.translatesAutoresizingMaskIntoConstraints = NO;
    [self.segmentedControl addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.segmentedControl];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 68.0;
    self.tableView.sectionHeaderTopPadding = 12.0;
    [self.view addSubview:self.tableView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.segmentedControl.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8.0],
        [self.segmentedControl.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [self.segmentedControl.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [self.segmentedControl.heightAnchor constraintEqualToConstant:32.0],
        [self.tableView.topAnchor constraintEqualToAnchor:self.segmentedControl.bottomAnchor constant:6.0],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(refreshPulled) forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = self.refreshControl;

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Search packages";
    self.searchController.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchController.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(storeDidChange:)
                                                 name:CYSileoStoreDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(ipaDidChange:)
                                                 name:CYIPAManagerDidChangeNotification
                                               object:nil];

    [self updateChrome];
    [self reloadAll];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reloadAll];
}

- (void)presentAlertWithTitle:(NSString *)title message:(NSString *)message
{
    if (self.presentedViewController) {
        // Let a dismissing alert or picker finish first, then show this one.
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf presentAlertWithTitle:title message:message];
        });
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)reloadAll
{
    CYSileoStore *store = CYSileoStore.sharedStore;
    self.sources = store.sources;
    self.allPackages = store.allPackages;
    self.installedPackages = store.installedPackages;
    self.ipaItems = CYIPAManager.sharedManager.items;
    [self applySearch];
    [self reloadSuggestions];
    [self.tableView reloadData];
}

- (void)applySearch
{
    NSString *query = [self.searchText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    if (query.length == 0) {
        self.filteredPackages = self.allPackages;
        return;
    }
    NSMutableArray<NSString *> *terms = [NSMutableArray array];
    for (NSString *term in [query componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
        if (term.length) [terms addObject:term];
    }
    if (terms.count == 0) {
        self.filteredPackages = self.allPackages;
        return;
    }
    self.filteredPackages = [self.allPackages filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CYSileoPackage *pkg, NSDictionary *bindings) {
        (void)bindings;
        NSString *haystack = [[NSString stringWithFormat:@"%@ %@ %@ %@ %@ %@",
                               pkg.name, pkg.identifier, pkg.shortDescription, pkg.author, pkg.section, pkg.repoName] lowercaseString];
        for (NSString *term in terms) {
            if (![haystack containsString:term]) return NO;
        }
        return YES;
    }]];
}

- (void)reloadSuggestions
{
    NSMutableSet<NSString *> *existing = [NSMutableSet set];
    for (CYSileoSource *source in self.sources) [existing addObject:source.urlString.lowercaseString];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *list = [NSMutableArray array];
    for (NSDictionary<NSString *, NSString *> *suggestion in [CYSileoStore suggestedSources]) {
        NSString *normalized = CYSileoNormalizeRepoURL(suggestion[@"url"]);
        if (normalized.length == 0) continue;
        if ([existing containsObject:normalized.lowercaseString]) continue;
        [list addObject:suggestion];
    }
    self.suggestions = list;
}

- (void)storeDidChange:(NSNotification *)note
{
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isViewLoaded) return;
        [self reloadAll];
    });
}

- (void)ipaDidChange:(NSNotification *)note
{
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isViewLoaded) return;
        self.ipaItems = CYIPAManager.sharedManager.items;
        if (self.segment == CYManagerSegmentIPAs) [self.tableView reloadData];
    });
}

- (void)updateChrome
{
    if (self.segment == CYManagerSegmentPackages) {
        self.navigationItem.searchController = self.searchController;
        self.navigationItem.hidesSearchBarWhenScrolling = NO;
    } else {
        if (self.navigationItem.searchController) self.navigationItem.searchController = nil;
        self.navigationItem.hidesSearchBarWhenScrolling = YES;
    }

    UIBarButtonItem *refresh = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                                             target:self
                                                                             action:@selector(refreshTapped)];
    switch (self.segment) {
        case CYManagerSegmentPackages:
            self.navigationItem.rightBarButtonItems = @[refresh];
            break;
        case CYManagerSegmentSources: {
            UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                 target:self
                                                                                 action:@selector(addSourceTapped)];
            self.navigationItem.rightBarButtonItems = @[add, refresh];
            break;
        }
        case CYManagerSegmentInstalled: {
            UIBarButtonItem *import = [[UIBarButtonItem alloc] initWithTitle:@"Import .deb"
                                                                       style:UIBarButtonItemStylePlain
                                                                      target:self
                                                                      action:@selector(importDebTapped)];
            self.navigationItem.rightBarButtonItems = @[import];
            break;
        }
        case CYManagerSegmentIPAs: {
            UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                 target:self
                                                                                 action:@selector(ipaAddTapped)];
            self.navigationItem.rightBarButtonItems = @[add];
            break;
        }
    }
}

- (void)segmentChanged:(UISegmentedControl *)sender
{
    self.segment = (CYManagerSegment)sender.selectedSegmentIndex;
    if (self.segment != CYManagerSegmentPackages && self.searchController.isActive) {
        self.searchController.active = NO;
    }
    [self updateChrome];
    [self applySearch];
    [self reloadSuggestions];
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointZero animated:NO];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
    NSString *text = searchController.searchBar.text ?: @"";
    if ([text isEqualToString:self.searchText]) return;
    self.searchText = text;
    if (self.segment != CYManagerSegmentPackages) return;
    [self applySearch];
    [self.tableView reloadData];
}

#pragma mark - Table data source

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return self.segment == CYManagerSegmentSources ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    switch (self.segment) {
        case CYManagerSegmentPackages:  return (NSInteger)self.filteredPackages.count;
        case CYManagerSegmentSources:   return section == 0 ? (NSInteger)self.sources.count : (NSInteger)self.suggestions.count;
        case CYManagerSegmentInstalled: return (NSInteger)self.installedPackages.count;
        case CYManagerSegmentIPAs:      return (NSInteger)self.ipaItems.count;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (self.segment == CYManagerSegmentSources) {
        if (section == 0) return self.sources.count ? @"Repositories" : nil;
        return self.suggestions.count ? @"Suggested Repositories" : nil;
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    switch (self.segment) {
        case CYManagerSegmentPackages: {
            if (self.sources.count == 0) {
                return @"No repositories yet. Open Sources to add a Cydia/Sileo repository, or import a local .deb from Installed.";
            }
            if (self.allPackages.count == 0) {
                return CYSileoStore.sharedStore.isRefreshing ? @"Refreshing repositories…"
                    : @"No packages are loaded yet. Pull to refresh.";
            }
            return [NSString stringWithFormat:@"%lu packages from %lu repositories. Packages are unpacked into Cyanide's own package store; dependencies are not resolved automatically.",
                    (unsigned long)self.allPackages.count, (unsigned long)self.sources.count];
        }
        case CYManagerSegmentSources: {
            if (section == 0) {
                if (self.sources.count == 0) {
                    return @"Add a Cydia/Sileo repository (a flat APT repo with Release and Packages indexes). Tap a suggestion below or + to enter a URL.";
                }
                return @"Swipe left to remove a repository. Tap one to browse its packages. Pull to refresh all.";
            }
            return self.suggestions.count ? @"Popular repositories known to serve current Cydia/Sileo packages." : nil;
        }
        case CYManagerSegmentInstalled: {
            if (self.installedPackages.count == 0) {
                return @"No packages installed yet. Install one from Packages or import a local .deb with Import .deb. Packages are unpacked into Cyanide's own package store (Documents/Cyanide/Manager/Debs).";
            }
            return @"Installed packages are unpacked into Cyanide's own package store. Stock iOS cannot load third-party jailbreak tweak dylibs into SpringBoard without a full jailbreak; Cyanide's built-in and JavaScript tweaks keep running from the Packages and Sources tabs.";
        }
        case CYManagerSegmentIPAs: {
            if (self.ipaItems.count == 0) {
                return @"No IPAs yet. Tap + to import from Files or download from a direct HTTPS link. IPAs dropped into Documents/Cyanide/Manager/IPAs in the Files app are picked up automatically.";
            }
            return @"iOS does not let apps install IPAs by themselves. Open an IPA and tap Install IPA… to hand it to your signing or installation app (AltStore, SideStore, ESign, Feather, TrollStore…).";
        }
    }
    return nil;
}

- (UITableViewCell *)sourceCellForRow:(NSInteger)row tableView:(UITableView *)tableView
{
    static NSString * const cellID = @"CYManagerSourceCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
    if (row >= (NSInteger)self.sources.count) return cell;
    CYSileoSource *source = self.sources[(NSUInteger)row];

    UIListContentConfiguration *config = [UIListContentConfiguration subtitleCellConfiguration];
    config.image = CYIconBadgeImage(@"tray.and.arrow.down.fill", UIColor.systemGreenColor, 32.0);
    config.imageProperties.reservedLayoutSize = CGSizeMake(32.0, 32.0);
    config.imageProperties.maximumSize = CGSizeMake(32.0, 32.0);
    config.imageToTextPadding = 12.0;
    config.text = source.displayName;
    config.textProperties.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];

    NSString *host = [NSURL URLWithString:source.urlString].host ?: source.urlString;
    NSUInteger count = source.packages.count ? source.packages.count : source.cachedPackageCount;
    NSString *detail = nil;
    UIColor *detailColor = [UIColor.labelColor colorWithAlphaComponent:0.55];
    if (source.isRefreshing) {
        detail = @"Refreshing…";
    } else if (source.lastError.length) {
        detail = [NSString stringWithFormat:@"Failed: %@", source.lastError];
        detailColor = UIColor.systemOrangeColor;
    } else if (source.lastRefreshed > 0) {
        static NSDateFormatter *formatter;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            formatter = [[NSDateFormatter alloc] init];
            formatter.dateStyle = NSDateFormatterShortStyle;
            formatter.timeStyle = NSDateFormatterShortStyle;
        });
        NSString *updated = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:source.lastRefreshed]];
        detail = [NSString stringWithFormat:@"%lu package%@ · %@ · updated %@",
                  (unsigned long)count, count == 1 ? @"" : @"s", host, updated];
    } else {
        detail = [NSString stringWithFormat:@"%@ · not refreshed yet", host];
    }
    config.secondaryText = detail;
    config.secondaryTextProperties.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
    config.secondaryTextProperties.color = detailColor;
    config.secondaryTextProperties.numberOfLines = 2;
    config.textToSecondaryTextVerticalPadding = 2.0;
    NSDirectionalEdgeInsets margins = config.directionalLayoutMargins;
    margins.top = 10.0;
    margins.bottom = 10.0;
    config.directionalLayoutMargins = margins;
    cell.contentConfiguration = config;

    if (source.isRefreshing) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner startAnimating];
        cell.accessoryView = spinner;
    } else {
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (UITableViewCell *)suggestionCellForRow:(NSInteger)row tableView:(UITableView *)tableView
{
    static NSString * const cellID = @"CYManagerSuggestionCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
    if (row >= (NSInteger)self.suggestions.count) return cell;
    NSDictionary<NSString *, NSString *> *suggestion = self.suggestions[(NSUInteger)row];

    UIListContentConfiguration *config = [UIListContentConfiguration subtitleCellConfiguration];
    config.image = CYIconBadgeImage(@"plus.circle.fill", UIColor.systemIndigoColor, 32.0);
    config.imageProperties.reservedLayoutSize = CGSizeMake(32.0, 32.0);
    config.imageProperties.maximumSize = CGSizeMake(32.0, 32.0);
    config.imageToTextPadding = 12.0;
    config.text = suggestion[@"name"];
    config.textProperties.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    config.secondaryText = [NSString stringWithFormat:@"%@ · %@", suggestion[@"note"] ?: @"", suggestion[@"url"] ?: @""];
    config.secondaryTextProperties.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
    config.secondaryTextProperties.color = [UIColor.labelColor colorWithAlphaComponent:0.55];
    config.secondaryTextProperties.numberOfLines = 2;
    config.textToSecondaryTextVerticalPadding = 2.0;
    NSDirectionalEdgeInsets margins = config.directionalLayoutMargins;
    margins.top = 10.0;
    margins.bottom = 10.0;
    config.directionalLayoutMargins = margins;
    cell.contentConfiguration = config;
    cell.accessoryView = CYPillBadge(@"ADD", UIColor.systemBlueColor);
    return cell;
}

- (UITableViewCell *)ipaCellForRow:(NSInteger)row tableView:(UITableView *)tableView
{
    static NSString * const cellID = @"CYManagerIPACell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
    if (row >= (NSInteger)self.ipaItems.count) return cell;
    CYIPAItem *item = self.ipaItems[(NSUInteger)row];

    UIListContentConfiguration *config = [UIListContentConfiguration subtitleCellConfiguration];
    UIImage *icon = [CYIPAManager.sharedManager iconForItem:item];
    config.image = icon ? icon : CYIconBadgeImage(@"app.badge.fill", UIColor.systemPurpleColor, 40.0);
    config.imageProperties.reservedLayoutSize = CGSizeMake(40.0, 40.0);
    config.imageProperties.maximumSize = CGSizeMake(40.0, 40.0);
    config.imageToTextPadding = 12.0;
    config.text = item.displayName;
    config.textProperties.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (item.version.length) {
        NSString *versionText = [@"v" stringByAppendingString:item.version];
        if (item.buildNumber.length && ![item.buildNumber isEqualToString:item.version]) {
            versionText = [versionText stringByAppendingFormat:@" (%@)", item.buildNumber];
        }
        [parts addObject:versionText];
    }
    if (item.bundleIdentifier.length) [parts addObject:item.bundleIdentifier];
    if (item.fileSize > 0) {
        [parts addObject:[NSByteCountFormatter stringFromByteCount:(long long)item.fileSize
                                                         countStyle:NSByteCountFormatterCountStyleFile]];
    }
    config.secondaryText = [parts componentsJoinedByString:@" · "];
    config.secondaryTextProperties.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
    config.secondaryTextProperties.color = [UIColor.labelColor colorWithAlphaComponent:0.55];
    config.secondaryTextProperties.numberOfLines = 2;
    config.textToSecondaryTextVerticalPadding = 2.0;
    NSDirectionalEdgeInsets margins = config.directionalLayoutMargins;
    margins.top = 10.0;
    margins.bottom = 10.0;
    config.directionalLayoutMargins = margins;
    cell.contentConfiguration = config;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    switch (self.segment) {
        case CYManagerSegmentPackages: {
            if (indexPath.row >= (NSInteger)self.filteredPackages.count) return [[UITableViewCell alloc] init];
            CYSileoPackage *pkg = self.filteredPackages[(NSUInteger)indexPath.row];
            CYSileoPackage *installed = [CYSileoStore.sharedStore installedPackageForIdentifier:pkg.identifier];
            BOOL hasUpdate = installed != nil && CYSileoCompareVersions(pkg.version, installed.version) == NSOrderedDescending;
            return CYPackageCell(tableView, pkg, installed != nil, hasUpdate);
        }
        case CYManagerSegmentSources:
            if (indexPath.section == 0) return [self sourceCellForRow:indexPath.row tableView:tableView];
            return [self suggestionCellForRow:indexPath.row tableView:tableView];
        case CYManagerSegmentInstalled: {
            if (indexPath.row >= (NSInteger)self.installedPackages.count) return [[UITableViewCell alloc] init];
            CYSileoPackage *pkg = self.installedPackages[(NSUInteger)indexPath.row];
            CYSileoPackage *repo = [self repoPackageForIdentifier:pkg.identifier];
            BOOL hasUpdate = repo != nil && CYSileoCompareVersions(repo.version, pkg.version) == NSOrderedDescending;
            return CYPackageCell(tableView, pkg, YES, hasUpdate);
        }
        case CYManagerSegmentIPAs:
            return [self ipaCellForRow:indexPath.row tableView:tableView];
    }
    return [[UITableViewCell alloc] init];
}

- (CYSileoPackage *)repoPackageForIdentifier:(NSString *)identifier
{
    for (CYSileoSource *source in CYSileoStore.sharedStore.sources) {
        for (CYSileoPackage *pkg in source.packages) {
            if ([pkg.identifier isEqualToString:identifier]) return pkg;
        }
    }
    return nil;
}

#pragma mark - Table delegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    switch (self.segment) {
        case CYManagerSegmentPackages: {
            if (indexPath.row >= (NSInteger)self.filteredPackages.count) return;
            CYPackageDetailViewController *detail =
                [[CYPackageDetailViewController alloc] initWithPackage:self.filteredPackages[(NSUInteger)indexPath.row]];
            [self.navigationController pushViewController:detail animated:YES];
            break;
        }
        case CYManagerSegmentSources: {
            if (indexPath.section == 0) {
                if (indexPath.row >= (NSInteger)self.sources.count) return;
                CYSourcePackagesViewController *vc =
                    [[CYSourcePackagesViewController alloc] initWithSource:self.sources[(NSUInteger)indexPath.row]];
                [self.navigationController pushViewController:vc animated:YES];
            } else {
                if (indexPath.row >= (NSInteger)self.suggestions.count) return;
                NSString *urlString = self.suggestions[(NSUInteger)indexPath.row][@"url"];
                if (urlString.length) [self addSourceWithURLString:urlString];
            }
            break;
        }
        case CYManagerSegmentInstalled: {
            if (indexPath.row >= (NSInteger)self.installedPackages.count) return;
            CYSileoPackage *installedPkg = self.installedPackages[(NSUInteger)indexPath.row];
            CYSileoPackage *repoPkg = [self repoPackageForIdentifier:installedPkg.identifier];
            CYPackageDetailViewController *detail =
                [[CYPackageDetailViewController alloc] initWithPackage:repoPkg ?: installedPkg];
            [self.navigationController pushViewController:detail animated:YES];
            break;
        }
        case CYManagerSegmentIPAs: {
            if (indexPath.row >= (NSInteger)self.ipaItems.count) return;
            CYIPADetailViewController *detail =
                [[CYIPADetailViewController alloc] initWithItem:self.ipaItems[(NSUInteger)indexPath.row]];
            [self.navigationController pushViewController:detail animated:YES];
            break;
        }
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath
{
    return self.segment == CYManagerSegmentSources && indexPath.section == 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    if (self.segment != CYManagerSegmentSources || indexPath.section != 0) return;
    if (indexPath.row >= (NSInteger)self.sources.count) return;
    CYSileoSource *source = self.sources[(NSUInteger)indexPath.row];
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"Remove %@?", source.displayName]
                         message:@"Its packages and cached index are removed from Cyanide. Downloaded .deb files stay in Documents/Cyanide/Manager/Debs."
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Remove" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        [CYSileoStore.sharedStore removeSource:source];
        [weakSelf reloadAll];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Sources

- (void)addSourceTapped
{
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Add Repository"
                         message:@"Paste a Cydia/Sileo repository URL. HTTPS only; the repository must serve Release and Packages indexes."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"https://havoc.app";
        textField.keyboardType = UIKeyboardTypeURL;
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak UIAlertController *weakAlert = alert;
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Add" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        NSString *text = weakAlert.textFields.firstObject.text ?: @"";
        [weakSelf addSourceWithURLString:text];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)addSourceWithURLString:(NSString *)urlString
{
    __weak typeof(self) weakSelf = self;
    [CYSileoStore.sharedStore addSourceWithURLString:urlString completion:^(CYSileoSource *source, NSError *error) {
        CYSileoViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf reloadAll];
        if (error) {
            [strongSelf presentAlertWithTitle:@"Could Not Add Repository"
                                      message:error.localizedDescription ?: @"The repository could not be loaded."];
        } else if (source) {
            UINotificationFeedbackGenerator *generator = [[UINotificationFeedbackGenerator alloc] init];
            [generator notificationOccurred:UINotificationFeedbackTypeSuccess];
        }
    }];
}

- (void)refreshTapped
{
    [self refreshSourcesReportingErrors:YES];
}

- (void)refreshPulled
{
    if (self.segment == CYManagerSegmentSources || self.segment == CYManagerSegmentPackages) {
        [self refreshSourcesReportingErrors:YES];
    } else {
        [self.refreshControl endRefreshing];
    }
}

- (void)refreshSourcesReportingErrors:(BOOL)reportErrors
{
    CYSileoStore *store = CYSileoStore.sharedStore;
    if (store.sources.count == 0) {
        [self.refreshControl endRefreshing];
        if (reportErrors) {
            [self presentAlertWithTitle:@"No Repositories" message:@"Add a Cydia/Sileo repository first from the Sources tab."];
        }
        return;
    }
    __weak typeof(self) weakSelf = self;
    [store refreshAllSourcesWithCompletion:^(NSUInteger refreshed, NSArray<NSString *> *errors) {
        (void)refreshed;
        CYSileoViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.refreshControl endRefreshing];
        [strongSelf reloadAll];
        if (errors.count && reportErrors) {
            [strongSelf presentAlertWithTitle:@"Some Repositories Failed"
                                      message:[errors componentsJoinedByString:@"\n"]];
        }
    }];
}

#pragma mark - Imports

- (void)importDebTapped
{
    UTType *type = [UTType typeWithFilenameExtension:@"deb"] ?: UTTypeData;
    self.pickerMode = CYManagerPickerModeDeb;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[type] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)ipaAddTapped
{
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Add IPA"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"Import from Files" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        [weakSelf ipaImportFromFiles];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Download from URL" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        [weakSelf ipaDownloadPrompt];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover) popover.barButtonItem = self.navigationItem.rightBarButtonItems.firstObject;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)ipaImportFromFiles
{
    UTType *type = [UTType typeWithFilenameExtension:@"ipa"] ?: UTTypeData;
    self.pickerMode = CYManagerPickerModeIPA;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[type] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)ipaDownloadPrompt
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Download IPA"
                                                                   message:@"Enter a direct HTTPS link to an .ipa file."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"https://example.com/App.ipa";
        textField.keyboardType = UIKeyboardTypeURL;
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak UIAlertController *weakAlert = alert;
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Download" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        NSString *text = weakAlert.textFields.firstObject.text ?: @"";
        [weakSelf startIPADownloadFromURLString:text];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)startIPADownloadFromURLString:(NSString *)urlString
{
    __weak typeof(self) weakSelf = self;
    [CYIPAManager.sharedManager downloadIPAFromURLString:urlString progress:nil completion:^(CYIPAItem *item, NSError *error) {
        CYSileoViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf reloadAll];
        if (error || !item) {
            [strongSelf presentAlertWithTitle:@"Download Failed"
                                      message:error.localizedDescription ?: @"The IPA could not be downloaded."];
            return;
        }
        UINotificationFeedbackGenerator *generator = [[UINotificationFeedbackGenerator alloc] init];
        [generator notificationOccurred:UINotificationFeedbackTypeSuccess];
        CYIPADetailViewController *detail = [[CYIPADetailViewController alloc] initWithItem:item];
        [strongSelf.navigationController pushViewController:detail animated:YES];
    }];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    (void)controller;
    NSURL *url = urls.firstObject;
    if (!url) return;
    __weak typeof(self) weakSelf = self;
    if (self.pickerMode == CYManagerPickerModeDeb) {
        [CYSileoStore.sharedStore prepareLocalDebAtURL:url completion:^(CYSileoPackage *package, NSError *error) {
            CYSileoViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (!package || error) {
                [strongSelf presentAlertWithTitle:@"Import Failed"
                                          message:error.localizedDescription ?: @"This file is not a valid .deb package."];
                return;
            }
            CYPackageDetailViewController *detail = [[CYPackageDetailViewController alloc] initWithPackage:package];
            [strongSelf.navigationController pushViewController:detail animated:YES];
        }];
    } else {
        [CYIPAManager.sharedManager importIPAAtURL:url progress:nil completion:^(CYIPAItem *item, NSError *error) {
            CYSileoViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf reloadAll];
            if (!item || error) {
                [strongSelf presentAlertWithTitle:@"Import Failed"
                                          message:error.localizedDescription ?: @"This file is not a valid IPA."];
                return;
            }
            UINotificationFeedbackGenerator *generator = [[UINotificationFeedbackGenerator alloc] init];
            [generator notificationOccurred:UINotificationFeedbackTypeSuccess];
            CYIPADetailViewController *detail = [[CYIPADetailViewController alloc] initWithItem:item];
            [strongSelf.navigationController pushViewController:detail animated:YES];
        }];
    }
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller
{
    (void)controller;
}

@end
