//
//  CYManagerUI.m
//  Cyanide
//

#import "CYManagerUI.h"
#import "CYIconBadge.h"

UIView *CYPillBadge(NSString *text, UIColor *color)
{
    UILabel *pill = [[UILabel alloc] init];
    pill.text = text;
    pill.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightHeavy];
    pill.textColor = color;
    pill.backgroundColor = [color colorWithAlphaComponent:0.15];
    pill.textAlignment = NSTextAlignmentCenter;
    [pill sizeToFit];
    CGRect frame = pill.frame;
    frame.size.width += 14.0;
    frame.size.height = 22.0;
    pill.frame = frame;
    pill.layer.cornerRadius = frame.size.height / 2.0;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.masksToBounds = YES;
    return pill;
}

UITableViewCell *CYPackageCell(UITableView *tableView,
                               CYSileoPackage *package,
                               BOOL installed,
                               BOOL hasUpdate)
{
    static NSString * const cellID = @"CYPackageCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
    }

    UIListContentConfiguration *config = [UIListContentConfiguration subtitleCellConfiguration];
    config.image = CYIconBadgeImage(@"shippingbox.fill", CYSpectrumColor((NSUInteger)package.name.hash), 32.0);
    config.imageProperties.reservedLayoutSize = CGSizeMake(32.0, 32.0);
    config.imageProperties.maximumSize = CGSizeMake(32.0, 32.0);
    config.imageToTextPadding = 12.0;
    config.text = package.name;
    config.textProperties.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];

    NSString *description = package.shortDescription ?: @"";
    if (description.length > 110) description = [[description substringToIndex:110] stringByAppendingString:@"…"];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (package.version.length) [parts addObject:[@"v" stringByAppendingString:package.version]];
    if (package.repoName.length) [parts addObject:package.repoName];
    if (description.length) [parts addObject:description];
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

    if (hasUpdate) {
        cell.accessoryView = CYPillBadge(@"UPDATE", UIColor.systemBlueColor);
    } else if (installed) {
        cell.accessoryView = CYPillBadge(@"INSTALLED", UIColor.systemGreenColor);
    } else {
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}
