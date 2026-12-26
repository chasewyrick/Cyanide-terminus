//
//  CYSileoViewController.h
//  Cyanide
//
//  Sileo/Cydia-style package manager: browse APT repositories, install and
//  remove .deb packages in Cyanide's package store, import local .deb files
//  and manage an IPA library.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CYManagerSegment) {
    CYManagerSegmentPackages = 0,
    CYManagerSegmentSources = 1,
    CYManagerSegmentInstalled = 2,
    CYManagerSegmentIPAs = 3,
};

@interface CYSileoViewController : UIViewController
- (instancetype)initWithInitialSegment:(CYManagerSegment)segment;
@end

NS_ASSUME_NONNULL_END
