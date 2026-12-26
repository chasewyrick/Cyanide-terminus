//
//  CYSileoModels.h
//  Cyanide
//
//  Data model for the Sileo/Cydia-style package manager: APT repository
//  sources, Packages-index stanzas and Debian version comparison.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CYSileoPackage : NSObject

@property (nonatomic, copy) NSString *identifier;          // Package
@property (nonatomic, copy) NSString *name;                // Name or identifier
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *architecture;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, copy) NSString *maintainer;
@property (nonatomic, copy) NSString *section;
@property (nonatomic, copy) NSString *shortDescription;    // first Description line
@property (nonatomic, copy) NSString *longDescription;     // full Description
@property (nonatomic, copy) NSString *depends;
@property (nonatomic, copy) NSString *conflicts;
@property (nonatomic, copy) NSString *replaces;
@property (nonatomic, copy) NSString *provides;
@property (nonatomic, copy) NSString *filename;            // raw Filename field
@property (nonatomic, copy) NSString *downloadURLString;   // resolved Filename
@property (nonatomic, copy) NSString *iconURLString;
@property (nonatomic, copy) NSString *depictionURLString;
@property (nonatomic, copy) NSString *sileoDepictionURLString;
@property (nonatomic, copy) NSString *homepageURLString;
@property (nonatomic, copy) NSString *sha256;
@property (nonatomic, copy) NSString *sha1;
@property (nonatomic, copy) NSString *md5;
@property (nonatomic, assign) unsigned long long size;            // .deb bytes
@property (nonatomic, assign) unsigned long long installedSize;   // KiB, per Debian policy
@property (nonatomic, copy) NSString *repoURLString;
@property (nonatomic, copy) NSString *repoName;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *rawFields;
// Set for a .deb the user imported from Files; install reads this file instead
// of downloading downloadURLString.
@property (nonatomic, copy, nullable) NSString *localDebPath;
@property (nonatomic, assign) BOOL localImport;

+ (nullable instancetype)packageFromFields:(NSDictionary<NSString *, NSString *> *)fields
                                 sourceURL:(NSString *)sourceURL
                                sourceName:(NSString *)sourceName;

// Parses one Debian control stanza (Packages index entry, control file).
// Continuation lines are folded: " ." becomes an empty line, other
// continuations join with "\n".
+ (NSDictionary<NSString *, NSString *> *)fieldsFromControlText:(NSString *)text;

+ (NSString *)formatByteSize:(unsigned long long)bytes;

@end

@interface CYSileoSource : NSObject

@property (nonatomic, copy) NSString *urlString;           // normalized, no trailing slash
@property (nonatomic, copy) NSString *name;                // Label / Origin / host
@property (nonatomic, copy) NSString *sourceDescription;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *architectures;
@property (nonatomic, copy) NSString *indexFileName;       // e.g. "Packages.xz"
@property (nonatomic, assign) NSTimeInterval lastRefreshed; // 0 = never
@property (nonatomic, copy, nullable) NSString *lastError;
@property (nonatomic, assign) NSUInteger cachedPackageCount;
@property (nonatomic, assign) BOOL isRefreshing;
@property (nonatomic, copy) NSArray<CYSileoPackage *> *packages;
// Raw index text (memory only) kept so a refresh can be compared cheaply.
@property (nonatomic, copy, nullable) NSString *indexText;

+ (instancetype)sourceWithURLString:(NSString *)urlString;
+ (instancetype)sourceFromMetadataDictionary:(NSDictionary *)dict;
- (NSDictionary<NSString *, id> *)metadataDictionary;
- (NSString *)displayName;

@end

// Debian version ordering (epoch:upstream-revision, dpkg's verrevcmp rules).
NSComparisonResult CYSileoCompareVersions(NSString *a, NSString *b);

// Trims, requires a host and returns the base URL without a trailing slash.
// Returns @"" for an unusable URL. Missing scheme defaults to https.
NSString *CYSileoNormalizeRepoURL(NSString *input);

NS_ASSUME_NONNULL_END
