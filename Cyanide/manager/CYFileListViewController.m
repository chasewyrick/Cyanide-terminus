//
//  CYFileListViewController.m
//  Cyanide
//

#import "CYFileListViewController.h"
#import "CYSileoModels.h"

@interface CYFileListViewController ()
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, id> *> *entries;
@property (nonatomic, assign) unsigned long long totalSize;
@end

@implementation CYFileListViewController

- (instancetype)initWithTitle:(NSString *)title
                      entries:(NSArray<NSDictionary<NSString *, id> *> *)entries
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        self.title = title;
        _entries = [entries copy] ?: @[];
        unsigned long long total = 0;
        for (NSDictionary *entry in _entries) {
            total += [entry[@"size"] isKindOfClass:NSNumber.class] ? [entry[@"size"] unsignedLongLongValue] : 0;
        }
        _totalSize = total;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 44.0;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return (NSInteger)self.entries.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (self.entries.count == 0) return @"This package did not unpack any regular files.";
    return [NSString stringWithFormat:@"%lu files · %@",
            (unsigned long)self.entries.count,
            [CYSileoPackage formatByteSize:self.totalSize]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString * const cellID = @"CYFileEntryCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:cellID];
    }
    if (indexPath.row >= (NSInteger)self.entries.count) return cell;
    NSDictionary *entry = self.entries[(NSUInteger)indexPath.row];
    NSString *path = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : @"";
    unsigned long long size = [entry[@"size"] isKindOfClass:NSNumber.class] ? [entry[@"size"] unsignedLongLongValue] : 0;

    UIListContentConfiguration *config = [UIListContentConfiguration valueCellConfiguration];
    config.text = path;
    config.textProperties.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    config.textProperties.color = UIColor.labelColor;
    config.textProperties.lineBreakMode = NSLineBreakByTruncatingMiddle;
    config.textProperties.numberOfLines = 1;
    config.secondaryText = [CYSileoPackage formatByteSize:size];
    config.secondaryTextProperties.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    config.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    cell.contentConfiguration = config;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

@end
