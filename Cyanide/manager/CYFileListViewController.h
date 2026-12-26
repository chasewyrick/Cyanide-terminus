//
//  CYFileListViewController.h
//  Cyanide
//
//  Read-only list of the files a package unpacked into Cyanide's package store.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface CYFileListViewController : UITableViewController
- (instancetype)initWithTitle:(NSString *)title
                      entries:(NSArray<NSDictionary<NSString *, id> *> *)entries;
@end

NS_ASSUME_NONNULL_END
