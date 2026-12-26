//
//  CYPackageDetailViewController.h
//  Cyanide
//
//  Sileo-style detail page for one repository or local .deb package.
//

#import <UIKit/UIKit.h>
#import "CYSileoModels.h"

NS_ASSUME_NONNULL_BEGIN

@interface CYPackageDetailViewController : UITableViewController
- (instancetype)initWithPackage:(CYSileoPackage *)package;
@end

NS_ASSUME_NONNULL_END
