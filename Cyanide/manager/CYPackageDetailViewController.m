//
//  CYPackageDetailViewController.m
//  Cyanide
//

#import "CYPackageDetailViewController.h"
#import "CYSileoStore.h"
#import "CYFileListViewController.h"
#import "CYManagerUI.h"
#import "CYIconBadge.h"

typedef NS_ENUM(NSInteger, CYDetailSectionKind) {
    CYDetailSectionAction = 0,
    CYDetailSectionInfo,
    CYDetailSectionDescription,
    CYDetailSectionDependencies,
    CYDetailSectionLinks,
    CYDetailSectionFiles,
};

@interface CYPackageDetailViewController ()
@property (nonatomic, strong) CYSileoPackage *package;
@property (nonatomic, strong, nullable) CYSileoPackage *installedPackage;
@property (nonatomic, copy) NSArray<NSNumber *> *sections;
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *infoRows;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *linkRows;
@property (nonatomic, copy) NSString *descriptionText;
@property (nonatomic, copy) NSString *dependencyText;
@property (nonatomic, assign) BOOL installing;
@property (nonatomic, copy, nullable) NSString *installStage;
@property (nonatomic, assign) CGFloat lastHeaderWidth;
@end

@implementation CYPackageDetailViewController

- (instancetype)initWithPackage:(CYSileoPackage *)package
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _package = package;
        _sections = @[];
        _infoRows = @[];
        _linkRows = @[];
        _descriptionText = @"";
        _dependencyText = @"";
    }
    return self;
}

- (BOOL)canInstall
{
    return self.package.localDebPath.length > 0 || self.package.downloadURLString.length > 0;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = self.package.name.length ? self.package.name : @"Package";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56.0;
    self.tableView.tableHeaderView = [self buildHeaderView];
    self.tableView.tableFooterView = [[UIView alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(storeDidChange:)
                                                 name:CYSileoStoreDidChangeNotification
                                               object:nil];
    [self reloadContent];
    [self.tableView reloadData];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reloadContent];
    [self.tableView reloadData];
    [self sizeHeaderToFit];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    if (fabs(self.tableView.bounds.size.width - self.lastHeaderWidth) > 0.5) [self sizeHeaderToFit];
}

- (void)sizeHeaderToFit
{
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    if (!header || width <= 0) return;
    self.lastHeaderWidth = width;
    [header setNeedsLayout];
    [header layoutIfNeeded];
    CGSize fit = [header systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                           withHorizontalFittingPriority:UILayoutPriorityRequired
                                 verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGRect frame = header.frame;
    frame.size = CGSizeMake(width, fit.height);
    header.frame = frame;
    self.tableView.tableHeaderView = header;
}

- (void)storeDidChange:(NSNotification *)note
{
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isViewLoaded) return;
        [self reloadContent];
        [self.tableView reloadData];
    });
}

- (void)presentAlertWithTitle:(NSString *)title message:(NSString *)message
{
    if (self.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Content

- (void)reloadContent
{
    CYSileoStore *store = CYSileoStore.sharedStore;
    self.installedPackage = [store installedPackageForIdentifier:self.package.identifier];
    CYSileoPackage *pkg = self.package;
    NSMutableArray<NSNumber *> *sections = [NSMutableArray array];

    if ([self canInstall] || self.installedPackage) [sections addObject:@(CYDetailSectionAction)];

    NSMutableArray<NSArray<NSString *> *> *info = [NSMutableArray array];
    void (^addInfo)(NSString *, NSString *) = ^(NSString *label, NSString *value) {
        if (label.length && value.length) [info addObject:@[label, value]];
    };
    addInfo(@"Identifier", pkg.identifier);
    addInfo(@"Version", pkg.version);
    if (self.installedPackage.version.length) addInfo(@"Installed Version", self.installedPackage.version);
    addInfo(@"Author", pkg.author);
    if (pkg.maintainer.length && ![pkg.maintainer isEqualToString:pkg.author]) addInfo(@"Maintainer", pkg.maintainer);
    addInfo(@"Section", pkg.section);
    addInfo(@"Architecture", pkg.architecture);
    if (pkg.size > 0) addInfo(@"Size", [CYSileoPackage formatByteSize:pkg.size]);
    if (pkg.installedSize > 0) addInfo(@"Unpacked Size", [CYSileoPackage formatByteSize:pkg.installedSize * 1024ULL]);
    addInfo(@"Repository", pkg.repoName);
    self.infoRows = info;
    if (info.count) [sections addObject:@(CYDetailSectionInfo)];

    NSString *description = pkg.longDescription.length ? pkg.longDescription : pkg.shortDescription;
    self.descriptionText = description ?: @"";
    if (self.descriptionText.length) [sections addObject:@(CYDetailSectionDescription)];

    NSMutableArray<NSString *> *dependencies = [NSMutableArray array];
    if (pkg.depends.length) [dependencies addObject:[@"Depends: " stringByAppendingString:pkg.depends]];
    if (pkg.conflicts.length) [dependencies addObject:[@"Conflicts: " stringByAppendingString:pkg.conflicts]];
    if (pkg.replaces.length) [dependencies addObject:[@"Replaces: " stringByAppendingString:pkg.replaces]];
    if (pkg.provides.length) [dependencies addObject:[@"Provides: " stringByAppendingString:pkg.provides]];
    self.dependencyText = [dependencies componentsJoinedByString:@"\n\n"];
    if (self.dependencyText.length) [sections addObject:@(CYDetailSectionDependencies)];

    NSMutableArray<NSDictionary<NSString *, NSString *> *> *links = [NSMutableArray array];
    void (^addLink)(NSString *, NSString *) = ^(NSString *title, NSString *url) {
        if (title.length && url.length) [links addObject:@{ @"title": title, @"url": url }];
    };
    addLink(@"Depiction", pkg.depictionURLString);
    addLink(@"Sileo Depiction", pkg.sileoDepictionURLString);
    addLink(@"Homepage", pkg.homepageURLString);
    if ([pkg.repoURLString.lowercaseString hasPrefix:@"https://"]) addLink(@"Repository URL", pkg.repoURLString);
    self.linkRows = links;
    if (links.count) [sections addObject:@(CYDetailSectionLinks)];

    if (self.installedPackage) [sections addObject:@(CYDetailSectionFiles)];
    self.sections = sections;
}

#pragma mark - Table

- (CYDetailSectionKind)kindForSection:(NSInteger)section
{
    return (CYDetailSectionKind)[self.sections[(NSUInteger)section] integerValue];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    switch ([self kindForSection:section]) {
        case CYDetailSectionAction:
            return ([self canInstall] ? 1 : 0) + (self.installedPackage ? 1 : 0);
        case CYDetailSectionInfo:
            return (NSInteger)self.infoRows.count;
        case CYDetailSectionDescription:
        case CYDetailSectionDependencies:
        case CYDetailSectionFiles:
            return 1;
        case CYDetailSectionLinks:
            return (NSInteger)self.linkRows.count;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    switch ([self kindForSection:section]) {
        case CYDetailSectionInfo:         return @"Information";
        case CYDetailSectionDescription:  return @"Description";
        case CYDetailSectionDependencies: return @"Dependencies";
        case CYDetailSectionLinks:        return @"Links";
        default:                          return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    switch ([self kindForSection:section]) {
        case CYDetailSectionAction:
            if (self.installing) return self.installStage.length ? self.installStage : @"Working…";
            if (self.installedPackage) {
                return [NSString stringWithFormat:@"Installed version %@ in Cyanide's package store.", self.installedPackage.version];
            }
            return @"Unpacks the package into Cyanide's package store. Stock iOS cannot load third-party jailbreak tweaks into SpringBoard without a full jailbreak.";
        case CYDetailSectionDependencies:
            return @"Dependency names are shown as the repository lists them; they are not installed automatically.";
        default:
            return nil;
    }
}

- (UITableViewCell *)installButtonCell
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    BOOL installed = self.installedPackage != nil;
    NSString *title;
    if (self.installing) {
        title = self.installStage.length ? self.installStage : @"Working…";
    } else if (!installed) {
        title = @"Install";
    } else if (CYSileoCompareVersions(self.package.version, self.installedPackage.version) == NSOrderedDescending) {
        title = [NSString stringWithFormat:@"Update to %@", self.package.version];
    } else {
        title = @"Reinstall";
    }

    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.title = title;
    config.baseBackgroundColor = self.installing ? UIColor.systemGrayColor : UIColor.systemBlueColor;
    config.baseForegroundColor = UIColor.whiteColor;
    config.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    config.showsActivityIndicator = self.installing;
    config.imagePadding = 8.0;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.configuration = config;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button addTarget:self action:@selector(installTapped) forControlEvents:UIControlEventTouchUpInside];
    [cell.contentView addSubview:button];

    UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [button.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [button.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [button.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:8.0],
        [button.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8.0],
        [button.heightAnchor constraintEqualToConstant:46.0],
    ]];
    return cell;
}

- (UITableViewCell *)uninstallCell
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *config = [UIListContentConfiguration cellConfiguration];
    config.text = @"Uninstall";
    config.textProperties.color = UIColor.systemRedColor;
    config.textProperties.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    config.textProperties.alignment = UIListContentTextAlignmentCenter;
    cell.contentConfiguration = config;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (UITableViewCell *)wrappedTextCellWithText:(NSString *)text font:(UIFont *)font color:(UIColor *)color
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.numberOfLines = 0;
    label.font = font;
    label.textColor = color;
    label.text = text;
    [cell.contentView addSubview:label];
    UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:margins.topAnchor constant:2.0],
        [label.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor constant:-2.0],
        [label.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [label.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
    ]];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    CYDetailSectionKind kind = [self kindForSection:indexPath.section];

    if (kind == CYDetailSectionAction) {
        if ([self canInstall] && indexPath.row == 0) return [self installButtonCell];
        return [self uninstallCell];
    }
    if (kind == CYDetailSectionInfo) {
        static NSString * const infoCellID = @"CYDetailInfoCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:infoCellID];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:infoCellID];
        NSArray<NSString *> *row = self.infoRows[(NSUInteger)indexPath.row];
        UIListContentConfiguration *config = [UIListContentConfiguration valueCellConfiguration];
        config.text = row[0];
        config.secondaryText = row[1];
        config.textProperties.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
        config.secondaryTextProperties.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
        config.secondaryTextProperties.color = UIColor.secondaryLabelColor;
        config.secondaryTextProperties.numberOfLines = 0;
        cell.contentConfiguration = config;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.accessoryView = nil;
        return cell;
    }
    if (kind == CYDetailSectionDescription) {
        return [self wrappedTextCellWithText:self.descriptionText
                                        font:[UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular]
                                       color:UIColor.labelColor];
    }
    if (kind == CYDetailSectionDependencies) {
        return [self wrappedTextCellWithText:self.dependencyText
                                        font:[UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular]
                                       color:UIColor.secondaryLabelColor];
    }
    if (kind == CYDetailSectionLinks) {
        static NSString * const linkCellID = @"CYDetailLinkCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:linkCellID];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:linkCellID];
        NSDictionary<NSString *, NSString *> *link = self.linkRows[(NSUInteger)indexPath.row];
        UIListContentConfiguration *config = [UIListContentConfiguration cellConfiguration];
        config.text = link[@"title"];
        config.textProperties.color = self.view.tintColor;
        cell.contentConfiguration = config;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }

    static NSString * const filesCellID = @"CYDetailFilesCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:filesCellID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:filesCellID];
    UIListContentConfiguration *config = [UIListContentConfiguration cellConfiguration];
    config.text = @"Installed Files";
    config.textProperties.color = self.view.tintColor;
    cell.contentConfiguration = config;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    CYDetailSectionKind kind = [self kindForSection:indexPath.section];

    if (kind == CYDetailSectionAction) {
        if ([self canInstall] && indexPath.row == 0) [self installTapped];
        else [self uninstallTapped];
        return;
    }
    if (kind == CYDetailSectionLinks) {
        if (indexPath.row >= (NSInteger)self.linkRows.count) return;
        NSURL *url = [NSURL URLWithString:self.linkRows[(NSUInteger)indexPath.row][@"url"]];
        if (!url) return;
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
        return;
    }
    if (kind == CYDetailSectionFiles) {
        NSError *error = nil;
        NSArray<NSDictionary<NSString *, id> *> *entries =
            [CYSileoStore.sharedStore installedFileEntriesForIdentifier:self.package.identifier error:&error];
        if (!entries) {
            [self presentAlertWithTitle:@"Package Files Unavailable"
                                message:error.localizedDescription ?: @"The installed files could not be listed."];
            return;
        }
        CYFileListViewController *list = [[CYFileListViewController alloc] initWithTitle:@"Installed Files" entries:entries];
        [self.navigationController pushViewController:list animated:YES];
    }
}

#pragma mark - Actions

- (void)installTapped
{
    if (self.installing || ![self canInstall]) return;
    self.installing = YES;
    self.installStage = @"Preparing…";
    [self.tableView reloadData];

    __weak typeof(self) weakSelf = self;
    [CYSileoStore.sharedStore installPackage:self.package progress:^(NSString *stage) {
        CYPackageDetailViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.installStage = stage;
        if (strongSelf.installing) [strongSelf.tableView reloadData];
    } completion:^(NSError *error) {
        CYPackageDetailViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.installing = NO;
        strongSelf.installStage = nil;
        [strongSelf reloadContent];
        [strongSelf.tableView reloadData];
        if (error) {
            [strongSelf presentAlertWithTitle:@"Installation Failed"
                                      message:error.localizedDescription ?: @"The package could not be installed."];
        } else {
            UINotificationFeedbackGenerator *generator = [[UINotificationFeedbackGenerator alloc] init];
            [generator notificationOccurred:UINotificationFeedbackTypeSuccess];
        }
    }];
}

- (void)uninstallTapped
{
    CYSileoPackage *installed = self.installedPackage;
    if (!installed || self.installing) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"Uninstall %@?", installed.name]
                         message:@"This removes the unpacked files from Cyanide's package store. The downloaded .deb stays in Documents/Cyanide/Manager/Debs."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Uninstall"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        (void)action;
        CYPackageDetailViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSError *error = nil;
        if (![CYSileoStore.sharedStore uninstallPackageWithIdentifier:installed.identifier error:&error]) {
            [strongSelf presentAlertWithTitle:@"Uninstall Failed"
                                      message:error.localizedDescription ?: @"The package could not be removed."];
        } else {
            UINotificationFeedbackGenerator *generator = [[UINotificationFeedbackGenerator alloc] init];
            [generator notificationOccurred:UINotificationFeedbackTypeSuccess];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Header

- (UIView *)buildHeaderView
{
    UIView *header = [[UIView alloc] init];

    UIImageView *iconView = [[UIImageView alloc] init];
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.image = CYIconBadgeImage(@"shippingbox.fill",
                                      CYSpectrumColor((NSUInteger)self.package.name.hash),
                                      60.0);
    [header addSubview:iconView];

    UILabel *nameLabel = [[UILabel alloc] init];
    nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    nameLabel.text = self.package.name;
    nameLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightBold];
    nameLabel.textColor = UIColor.labelColor;
    nameLabel.textAlignment = NSTextAlignmentCenter;
    nameLabel.numberOfLines = 2;
    [header addSubview:nameLabel];

    UILabel *subLabel = [[UILabel alloc] init];
    subLabel.translatesAutoresizingMaskIntoConstraints = NO;
    subLabel.text = [NSString stringWithFormat:@"v%@  ·  %@", self.package.version, self.package.repoName];
    subLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    subLabel.textColor = [UIColor.labelColor colorWithAlphaComponent:0.45];
    subLabel.textAlignment = NSTextAlignmentCenter;
    subLabel.numberOfLines = 1;
    [header addSubview:subLabel];

    [NSLayoutConstraint activateConstraints:@[
        [iconView.topAnchor constraintEqualToAnchor:header.topAnchor constant:16.0],
        [iconView.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [iconView.widthAnchor constraintEqualToConstant:60.0],
        [iconView.heightAnchor constraintEqualToConstant:60.0],
        [nameLabel.topAnchor constraintEqualToAnchor:iconView.bottomAnchor constant:10.0],
        [nameLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16.0],
        [nameLabel.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16.0],
        [subLabel.topAnchor constraintEqualToAnchor:nameLabel.bottomAnchor constant:4.0],
        [subLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16.0],
        [subLabel.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16.0],
        [subLabel.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-14.0],
    ]];
    return header;
}

@end
