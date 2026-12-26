//
//  CYIPAManager.h
//  Cyanide
//
//  Local IPA library: imports or downloads .ipa files, reads the app's
//  Info.plist and icon straight from the zip, and keeps them in
//  Documents/Cyanide/Manager/IPAs so they can be handed to a signing or
//  installation app through the share sheet. iOS does not let a sandboxed app
//  install an IPA into /var/containers/Bundle/Application by itself.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString * const CYIPAManagerDidChangeNotification;

@interface CYIPAItem : NSObject
@property (nonatomic, copy) NSString *fileName;          // inside Documents/Cyanide/Manager/IPAs
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *buildNumber;
@property (nonatomic, copy) NSString *minimumOSVersion;
@property (nonatomic, copy) NSString *appExecutable;
@property (nonatomic, assign) unsigned long long fileSize;
@property (nonatomic, strong) NSDate *importedAt;
@property (nonatomic, copy) NSString *iconFileName;      // inside Application Support/.../IPAIcons, "" if none
@property (nonatomic, readonly) NSString *filePath;      // absolute path to the .ipa
@property (nonatomic, readonly) NSString *iconPath;      // absolute path to the cached PNG, "" if none
- (NSDictionary<NSString *, id> *)dictionaryRepresentation;
+ (instancetype)itemFromDictionary:(NSDictionary *)dict;
@end

@interface CYIPAManager : NSObject

+ (instancetype)sharedManager;

@property (nonatomic, readonly, copy) NSArray<CYIPAItem *> *items;

- (void)importIPAAtURL:(NSURL *)url
              progress:(nullable void (^)(NSString *stage))progress
            completion:(void (^)(CYIPAItem * _Nullable item, NSError * _Nullable error))completion;
- (void)downloadIPAFromURLString:(NSString *)urlString
                        progress:(nullable void (^)(NSString *stage))progress
                      completion:(void (^)(CYIPAItem * _Nullable item, NSError * _Nullable error))completion;
- (BOOL)deleteItem:(CYIPAItem *)item error:(NSError **)error;
// Re-scans the IPAs folder for .ipa files dropped there through the Files app.
- (void)rescanLibrary;

- (nullable UIImage *)iconForItem:(CYIPAItem *)item;

@end

NS_ASSUME_NONNULL_END
