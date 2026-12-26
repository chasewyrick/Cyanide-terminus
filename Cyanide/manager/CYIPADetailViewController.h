//
//  CYIPADetailViewController.h
//  Cyanide
//

#import <UIKit/UIKit.h>
#import "CYIPAManager.h"

NS_ASSUME_NONNULL_BEGIN

@interface CYIPADetailViewController : UITableViewController
- (instancetype)initWithItem:(CYIPAItem *)item;
@end

NS_ASSUME_NONNULL_END
