//
//  CYIPADetailViewController.m
//  Cyanide
//

#import "CYIPADetailViewController.h"
#import "CYIconBadge.h"

@interface CYIPADetailViewController ()
@property (nonatomic, strong) CYIPAItem *item;
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *infoRows;
@property (nonatomic, assign) CGFloat lastHeaderWidth;
@end

@implementation CYIPADetailViewController

- (instancetype)initWithItem:(CYIPAItem *)item
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _item = item;
        _infoRows = @[];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = self.item.displayName.length ? self.item.displayName : @"IPA";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 52.0;
    self.tableView.tableHeaderView = [self buildHeaderView];
    self.tableView.tableFooterView = [[UIView alloc] init];
    [self reloadInfo];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reloadInfo];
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

- (void)reloadInfo
{
    CYIPAItem *item = self.item;
    NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
    void (^add)(NSString *, NSString *) = ^(NSString *label, NSString *value) {
        if (label.length && value.length) [rows addObject:@[label, value]];
    };
    add(@"Bundle ID", item.bundleIdentifier);
    add(@"Version", item.version);
    add(@"Build", item.buildNumber);
    add(@"Minimum iOS", item.minimumOSVersion);
    if (item.fileSize > 0) add(@"Size", [NSByteCountFormatter stringFromByteCount:(long long)item.fileSize
                                                                       countStyle:NSByteCountFormatterCountStyleFile]);
    if (item.importedAt) {
        static NSDateFormatter *formatter;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            formatter = [[NSDateFormatter alloc] init];
            formatter.dateStyle = NSDateFormatterMediumStyle;
            formatter.timeStyle = NSDateFormatterShortStyle;
        });
        add(@"Imported", [formatter stringFromDate:item.importedAt]);
    }
    add(@"File", item.fileName);
    add(@"Executable", item.appExecutable);
    self.infoRows = rows;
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

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == 0) return 1;
    if (section == 1) return (NSInteger)self.infoRows.count;
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 1) return @"Information";
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0) {
        return @"iOS does not let an app install an IPA by itself. Tap Install IPA… and choose your signing or installation app in the share sheet — AltStore, SideStore, ESign, Feather or TrollStore — or save it to Files.";
    }
    return nil;
}

- (UITableViewCell *)installButtonCell
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.title = @"Install IPA…";
    config.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
    config.imagePadding = 8.0;
    config.baseBackgroundColor = UIColor.systemBlueColor;
    config.baseForegroundColor = UIColor.whiteColor;
    config.cornerStyle = UIButtonConfigurationCornerStyleMedium;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.configuration = config;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button addTarget:self action:@selector(shareTapped) forControlEvents:UIControlEventTouchUpInside];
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

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0) return [self installButtonCell];

    if (indexPath.section == 1) {
        static NSString * const infoCellID = @"CYIPAInfoCell";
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
        return cell;
    }

    static NSString * const deleteCellID = @"CYIPADeleteCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:deleteCellID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:deleteCellID];
    UIListContentConfiguration *config = [UIListContentConfiguration cellConfiguration];
    config.text = @"Delete IPA";
    config.textProperties.color = UIColor.systemRedColor;
    config.textProperties.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    config.textProperties.alignment = UIListContentTextAlignmentCenter;
    cell.contentConfiguration = config;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 2) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"Delete %@?", self.item.displayName]
                         message:@"The IPA file is removed from Cyanide's IPA folder."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        (void)action;
        CYIPADetailViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSError *error = nil;
        if (![CYIPAManager.sharedManager deleteItem:strongSelf.item error:&error]) {
            [strongSelf presentAlertWithTitle:@"Delete Failed"
                                      message:error.localizedDescription ?: @"The IPA could not be deleted."];
            return;
        }
        [strongSelf.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Actions

- (void)shareTapped
{
    NSString *path = self.item.filePath;
    if (path.length == 0 || ![NSFileManager.defaultManager fileExistsAtPath:path]) {
        [self presentAlertWithTitle:@"IPA Missing" message:@"The IPA file is no longer in Cyanide's IPA folder."];
        return;
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                                          applicationActivities:nil];
    UIPopoverPresentationController *popover = activity.popoverPresentationController;
    if (popover) {
        popover.sourceView = self.view;
        popover.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1.0, 1.0);
        popover.permittedArrowDirections = 0;
    }
    [self presentViewController:activity animated:YES completion:nil];
}

#pragma mark - Header

- (UIView *)buildHeaderView
{
    UIView *header = [[UIView alloc] init];

    UIImageView *iconView = [[UIImageView alloc] init];
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    iconView.contentMode = UIViewContentModeScaleAspectFill;
    iconView.clipsToBounds = YES;
    iconView.layer.cornerRadius = 16.0;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.backgroundColor = [UIColor secondarySystemFillColor];
    UIImage *icon = [CYIPAManager.sharedManager iconForItem:self.item];
    iconView.image = icon ?: CYIconBadgeImage(@"app.badge.fill", UIColor.systemPurpleColor, 72.0);
    [header addSubview:iconView];

    UILabel *nameLabel = [[UILabel alloc] init];
    nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    nameLabel.text = self.item.displayName;
    nameLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightBold];
    nameLabel.textColor = UIColor.labelColor;
    nameLabel.textAlignment = NSTextAlignmentCenter;
    nameLabel.numberOfLines = 2;
    [header addSubview:nameLabel];

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (self.item.version.length) {
        NSString *versionText = [@"v" stringByAppendingString:self.item.version];
        if (self.item.buildNumber.length && ![self.item.buildNumber isEqualToString:self.item.version]) {
            versionText = [versionText stringByAppendingFormat:@" (%@)", self.item.buildNumber];
        }
        [parts addObject:versionText];
    }
    if (self.item.fileSize > 0) {
        [parts addObject:[NSByteCountFormatter stringFromByteCount:(long long)self.item.fileSize
                                                         countStyle:NSByteCountFormatterCountStyleFile]];
    }
    UILabel *subLabel = [[UILabel alloc] init];
    subLabel.translatesAutoresizingMaskIntoConstraints = NO;
    subLabel.text = [parts componentsJoinedByString:@"  ·  "];
    subLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    subLabel.textColor = [UIColor.labelColor colorWithAlphaComponent:0.45];
    subLabel.textAlignment = NSTextAlignmentCenter;
    [header addSubview:subLabel];

    [NSLayoutConstraint activateConstraints:@[
        [iconView.topAnchor constraintEqualToAnchor:header.topAnchor constant:16.0],
        [iconView.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [iconView.widthAnchor constraintEqualToConstant:72.0],
        [iconView.heightAnchor constraintEqualToConstant:72.0],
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
