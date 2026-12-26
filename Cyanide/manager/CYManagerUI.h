//
//  CYManagerUI.h
//  Cyanide
//
//  Shared cell helpers for the package manager screens.
//

#import <UIKit/UIKit.h>
#import "CYSileoModels.h"

NS_ASSUME_NONNULL_BEGIN

// Small rounded pill label used as a table cell accessory ("INSTALLED",
// "UPDATE", "ADD"). Returned view sizes itself from the text.
UIView *CYPillBadge(NSString *text, UIColor *color);

// Configured subtitle cell for a package row: spectrum icon, name, a second
// line with version, repository and short description, and an INSTALLED or
// UPDATE pill when `installed` / `hasUpdate` are set.
UITableViewCell *CYPackageCell(UITableView *tableView,
                               CYSileoPackage *package,
                               BOOL installed,
                               BOOL hasUpdate);

NS_ASSUME_NONNULL_END
