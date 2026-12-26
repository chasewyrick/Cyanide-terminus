//
//  CYSileoStore.h
//  Cyanide
//
//  Sileo/Cydia-style repository and package store. Fetches flat APT
//  repositories (Release + Packages[.xz/.gz/.bz2/.zst]), parses package
//  metadata, downloads and verifies .deb files, and unpacks them into
//  Cyanide's own package store inside the app sandbox.
//

#import <Foundation/Foundation.h>
#import "CYSileoModels.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString * const CYSileoStoreDidChangeNotification;

// Sandbox locations shared with the manager UI and the IPA library.
NSString *CYManagerDocumentsDirectory(void);   // Documents/Cyanide/Manager
NSString *CYManagerDebsDirectory(void);        // Documents/Cyanide/Manager/Debs
NSString *CYManagerIPAsDirectory(void);        // Documents/Cyanide/Manager/IPAs
NSString *CYManagerSupportDirectory(void);     // Application Support/Cyanide/Manager

@interface CYSileoStore : NSObject

+ (instancetype)sharedStore;

@property (nonatomic, readonly, copy) NSArray<CYSileoSource *> *sources;
@property (nonatomic, readonly, copy) NSArray<CYSileoPackage *> *installedPackages;
@property (nonatomic, readonly) BOOL isRefreshing;
// Every package from every source, sorted by display name.
@property (nonatomic, readonly, copy) NSArray<CYSileoPackage *> *allPackages;

// Curated repositories that still serve current packages (name, url, note).
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)suggestedSources;

- (nullable CYSileoSource *)sourceForURLString:(NSString *)urlString;
// First package with this identifier across sources, else the installed one.
- (nullable CYSileoPackage *)packageForIdentifier:(NSString *)identifier;
- (nullable CYSileoPackage *)installedPackageForIdentifier:(NSString *)identifier;
- (nullable NSString *)installedVersionForIdentifier:(NSString *)identifier;
- (nullable NSDate *)installedDateForIdentifier:(NSString *)identifier;

- (void)addSourceWithURLString:(NSString *)urlString
                    completion:(void (^)(CYSileoSource * _Nullable source, NSError * _Nullable error))completion;
- (void)refreshSource:(CYSileoSource *)source
           completion:(nullable void (^)(NSError * _Nullable error))completion;
- (void)refreshAllSourcesWithCompletion:(nullable void (^)(NSUInteger refreshedCount,
                                                          NSArray<NSString *> *errors))completion;
- (void)removeSource:(CYSileoSource *)source;

// Downloads (or reads a local import), verifies, unpacks and registers a
// package. Progress stages arrive on the main queue; completion on main.
- (void)installPackage:(CYSileoPackage *)package
              progress:(nullable void (^)(NSString *stage))progress
            completion:(void (^)(NSError * _Nullable error))completion;
- (BOOL)uninstallPackageWithIdentifier:(NSString *)identifier error:(NSError **)error;
// Relative payload paths + sizes for the installed package, sorted by path.
- (NSArray<NSDictionary<NSString *, id> *> *)installedFileEntriesForIdentifier:(NSString *)identifier
                                                                          error:(NSError **)error;

// Copies a user-picked .deb into the Deb folder and reads its control metadata.
// The returned package is not installed yet; pass it to -installPackage:.
- (void)prepareLocalDebAtURL:(NSURL *)url
                  completion:(void (^)(CYSileoPackage * _Nullable package, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
