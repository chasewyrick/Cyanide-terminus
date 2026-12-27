//
//  CYSileoStore.m
//  Cyanide
//

#import "CYSileoStore.h"
#import "CYSileoModels.h"
#import "../SBLArchiveExtractor.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>

NSString * const CYSileoStoreDidChangeNotification = @"CYSileoStoreDidChangeNotification";

#pragma mark - Paths

static NSString *CYBaseDirectory(NSSearchPathDirectory directory)
{
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(directory, NSUserDomainMask, YES);
    NSString *base = paths.firstObject ?: NSTemporaryDirectory();
    return [base stringByAppendingPathComponent:@"Cyanide/Manager"];
}

NSString *CYManagerDocumentsDirectory(void)
{
    return CYBaseDirectory(NSDocumentDirectory);
}

NSString *CYManagerDebsDirectory(void)
{
    return [CYManagerDocumentsDirectory() stringByAppendingPathComponent:@"Debs"];
}

NSString *CYManagerIPAsDirectory(void)
{
    return [CYManagerDocumentsDirectory() stringByAppendingPathComponent:@"IPAs"];
}

NSString *CYManagerSupportDirectory(void)
{
    return CYBaseDirectory(NSApplicationSupportDirectory);
}

static NSString *CYManagerInstalledDirectory(void)
{
    return [CYManagerSupportDirectory() stringByAppendingPathComponent:@"Installed"];
}

static NSString *CYManagerRepoCacheDirectory(void)
{
    return [CYManagerSupportDirectory() stringByAppendingPathComponent:@"Repos"];
}

#pragma mark - Small helpers

static NSError *CYMakeError(NSString *message)
{
    return [NSError errorWithDomain:@"com.cyanide.manager"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Unknown error"}];
}

static BOOL CYEnsureDirectory(NSString *path)
{
    if (path.length == 0) return NO;
    return [NSFileManager.defaultManager createDirectoryAtPath:path
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
}

// Package identifiers and versions come from remote repository indexes, so
// they are never used raw as path components.
static NSString *CYSafeFileComponent(NSString *value)
{
    if (![value isKindOfClass:NSString.class] || value.length == 0) return @"unknown";
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < value.length && out.length < 80; i++) {
        unichar c = [value characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
            c == '+' || c == '.' || c == '-' || c == '_') {
            [out appendFormat:@"%C", c];
        } else {
            [out appendString:@"_"];
        }
    }
    NSString *result = out.length ? out : @"unknown";
    if ([result isEqualToString:@"."] || [result isEqualToString:@".."]) result = @"pkg";
    return result;
}

static NSString *CYRelativePathUnder(NSString *directory, NSString *path)
{
    NSString *prefix = [directory hasSuffix:@"/"] ? directory : [directory stringByAppendingString:@"/"];
    if ([path hasPrefix:prefix]) return [path substringFromIndex:prefix.length];
    return @"";
}

static NSString *CYSHA1Hex(NSString *string)
{
    NSData *data = [string dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static NSString *CYFileDigestHex(NSString *path, NSString *algorithm)
{
    NSInputStream *stream = [NSInputStream inputStreamWithFileAtPath:path];
    if (!stream) return nil;
    [stream open];
    BOOL useSHA256 = [algorithm isEqualToString:@"sha256"];
    BOOL useSHA1 = [algorithm isEqualToString:@"sha1"];
    CC_SHA256_CTX sha256;
    CC_SHA1_CTX sha1;
    CC_MD5_CTX md5;
    if (useSHA256) CC_SHA256_Init(&sha256);
    else if (useSHA1) CC_SHA1_Init(&sha1);
    else CC_MD5_Init(&md5);

    uint8_t buffer[65536];
    NSInteger got = 0;
    BOOL failed = NO;
    while ((got = [stream read:buffer maxLength:sizeof(buffer)]) > 0) {
        if (useSHA256) CC_SHA256_Update(&sha256, buffer, (CC_LONG)got);
        else if (useSHA1) CC_SHA1_Update(&sha1, buffer, (CC_LONG)got);
        else CC_MD5_Update(&md5, buffer, (CC_LONG)got);
    }
    if (got < 0) failed = YES;
    [stream close];
    if (failed) return nil;

    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    size_t length = 0;
    if (useSHA256) {
        CC_SHA256_Final(digest, &sha256);
        length = CC_SHA256_DIGEST_LENGTH;
    } else if (useSHA1) {
        CC_SHA1_Final(digest, &sha1);
        length = CC_SHA1_DIGEST_LENGTH;
    } else {
        CC_MD5_Final(digest, &md5);
        length = CC_MD5_DIGEST_LENGTH;
    }
    NSMutableString *hex = [NSMutableString stringWithCapacity:length * 2];
    for (size_t i = 0; i < length; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

#pragma mark - Index decoding and parsing

// Decompresses a Packages index by its magic bytes (not by URL alone), then
// returns UTF-8 (or Latin-1 fallback) text when it looks like a control index.
static NSString *CYDecodeIndexData(NSData *data, NSError **error)
{
    if (data.length == 0) {
        if (error) *error = CYMakeError(@"The package index is empty.");
        return nil;
    }
    const uint8_t *b = data.bytes;
    const NSUInteger cap = 96u * 1024u * 1024u;
    NSData *decoded = nil;
    if (data.length >= 2 && b[0] == 0x1f && b[1] == 0x8b) {
        decoded = SBLDecompressGzip(data, cap, error);
    } else if (data.length >= 6 && b[0] == 0xFD && b[1] == 0x37 && b[2] == 0x7A &&
               b[3] == 0x58 && b[4] == 0x5A && b[5] == 0x00) {
        decoded = SBLDecompressXZ(data, cap, error);
    } else if (data.length >= 3 && b[0] == 'B' && b[1] == 'Z' && b[2] == 'h') {
        decoded = SBLDecompressBzip2(data, cap, error);
    } else if (data.length >= 4 && b[0] == 0x28 && b[1] == 0xB5 && b[2] == 0x2F && b[3] == 0xFD) {
        decoded = SBLDecompressZstd(data, cap, error);
    } else {
        decoded = data;
    }
    if (!decoded) return nil;
    NSString *text = [[NSString alloc] initWithData:decoded encoding:NSUTF8StringEncoding];
    if (!text) text = [[NSString alloc] initWithData:decoded encoding:NSISOLatin1StringEncoding];
    if (text.length == 0) {
        if (error) *error = CYMakeError(@"The package index could not be decoded.");
        return nil;
    }
    if (![text containsString:@"Package:"]) {
        if (error) *error = CYMakeError(@"The server did not return a Packages index.");
        return nil;
    }
    return text;
}

static NSArray<CYSileoPackage *> *CYParseIndex(NSString *text, NSString *sourceURL, NSString *sourceName)
{
    NSMutableArray<CYSileoPackage *> *out = [NSMutableArray array];
    if (![text isKindOfClass:NSString.class] || text.length == 0) return out;
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableString *stanza = [NSMutableString string];
    for (NSUInteger i = 0; i <= lines.count; i++) {
        NSString *line = i < lines.count ? lines[i] : @"";
        if ([line hasSuffix:@"\r"]) line = [line substringToIndex:line.length - 1];
        if (line.length == 0) {
            if (stanza.length > 0) {
                NSDictionary<NSString *, NSString *> *fields = [CYSileoPackage fieldsFromControlText:stanza];
                CYSileoPackage *pkg = [CYSileoPackage packageFromFields:fields
                                                              sourceURL:sourceURL
                                                             sourceName:sourceName];
                if (pkg) [out addObject:pkg];
                [stanza setString:@""];
            }
        } else {
            [stanza appendString:line];
            [stanza appendString:@"\n"];
        }
    }
    return out;
}

static NSString *CYTrimmed(id value)
{
    return [value isKindOfClass:NSString.class]
        ? [(NSString *)value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
        : @"";
}

#pragma mark - Store

@interface CYSileoStore ()
@property (nonatomic, strong) NSMutableArray<CYSileoSource *> *mSources;
@property (nonatomic, copy) NSArray<CYSileoPackage *> *mInstalled;
@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary *> *installedRecords;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) dispatch_queue_t workQueue;
@property (nonatomic, assign) NSInteger activeRefreshes;
@end

@implementation CYSileoStore

+ (instancetype)sharedStore
{
    static CYSileoStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [[CYSileoStore alloc] init]; });
    return store;
}

- (instancetype)init
{
    if ((self = [super init])) {
        _mSources = [NSMutableArray array];
        _mInstalled = @[];
        _installedRecords = @{};
        _workQueue = dispatch_queue_create("com.cyanide.manager.store", DISPATCH_QUEUE_SERIAL);

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.URLCache = nil;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        cfg.timeoutIntervalForRequest = 30.0;
        cfg.timeoutIntervalForResource = 300.0;
        cfg.HTTPMaximumConnectionsPerHost = 4;
        _session = [NSURLSession sessionWithConfiguration:cfg];

        [self loadSourcesMetadata];
        [self loadInstalled];
        [self loadCachedIndexes];
    }
    return self;
}

#pragma mark Queries

- (NSArray<CYSileoSource *> *)sources
{
    return [self.mSources copy];
}

- (NSArray<CYSileoPackage *> *)installedPackages
{
    return self.mInstalled;
}

- (BOOL)isRefreshing
{
    return self.activeRefreshes > 0;
}

- (NSArray<CYSileoPackage *> *)allPackages
{
    NSMutableArray<CYSileoPackage *> *all = [NSMutableArray array];
    for (CYSileoSource *source in self.mSources) {
        if (source.packages.count) [all addObjectsFromArray:source.packages];
    }
    [all sortUsingComparator:^NSComparisonResult(CYSileoPackage *a, CYSileoPackage *b) {
        NSComparisonResult r = [a.name localizedCaseInsensitiveCompare:b.name];
        if (r != NSOrderedSame) return r;
        r = [a.identifier localizedCaseInsensitiveCompare:b.identifier];
        if (r != NSOrderedSame) return r;
        return [a.repoName localizedCaseInsensitiveCompare:b.repoName];
    }];
    return all;
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)suggestedSources
{
    // The list lives in Cyanide/manager/manager-sources.json, bundled into the
    // app, so repositories can be added or reordered without touching code.
    NSURL *jsonURL = [NSBundle.mainBundle URLForResource:@"manager-sources" withExtension:@"json"];
    NSData *jsonData = jsonURL ? [NSData dataWithContentsOfURL:jsonURL options:0 error:NULL] : nil;
    if (jsonData.length) {
        id json = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:NULL];
        NSArray *rawSources = nil;
        if ([json isKindOfClass:NSDictionary.class]) {
            id value = ((NSDictionary *)json)[@"sources"];
            if ([value isKindOfClass:NSArray.class]) rawSources = value;
        } else if ([json isKindOfClass:NSArray.class]) {
            rawSources = json;
        }
        NSMutableArray<NSDictionary<NSString *, NSString *> *> *parsed = [NSMutableArray array];
        for (id item in rawSources) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSString *name = CYTrimmed(item[@"name"]);
            NSString *url = CYTrimmed(item[@"url"]);
            if (name.length == 0 || url.length == 0) continue;
            [parsed addObject:@{ @"name": name, @"url": url, @"note": CYTrimmed(item[@"note"]) }];
        }
        if (parsed.count) return [parsed copy];
    }
    // Fallback if the bundled JSON is missing or invalid.
    return @[
        @{ @"name": @"Wyrick's Repo", @"url": @"https://wyrickrepo.com",          @"note": @"Tweaks, utilities and jailbreak tools by Wyrick" },
        @{ @"name": @"Havoc",         @"url": @"https://havoc.app",               @"note": @"Large modern rootless repository" },
        @{ @"name": @"Chariz",        @"url": @"https://repo.chariz.com",         @"note": @"Popular paid and free tweaks" },
        @{ @"name": @"Packix",        @"url": @"https://repo.packix.com",         @"note": @"Archived marketplace archive" },
        @{ @"name": @"Dynastic",      @"url": @"https://repo.dynastic.co",        @"note": @"Community repository" },
        @{ @"name": @"Julio Verne",   @"url": @"https://julioverne.github.io",    @"note": @"Prolific developer repository" },
        @{ @"name": @"ichitaso",      @"url": @"https://cydia.ichitaso.com",      @"note": @"Developer repository" },
        @{ @"name": @"AnthoPak",      @"url": @"https://repo.anthopak.dev",       @"note": @"Developer repository" },
        @{ @"name": @"Sileo Repo",    @"url": @"https://repo.getsileo.app",       @"note": @"Sileo packages and libraries" },
        @{ @"name": @"ElleKit",       @"url": @"https://ellekit.space",           @"note": @"ElleKit injection libraries and tools" },
    ];
}

- (nullable CYSileoSource *)sourceForURLString:(NSString *)urlString
{
    NSString *normalized = CYSileoNormalizeRepoURL(urlString);
    if (normalized.length == 0) return nil;
    for (CYSileoSource *source in self.mSources) {
        if ([source.urlString caseInsensitiveCompare:normalized] == NSOrderedSame) return source;
    }
    return nil;
}

- (nullable CYSileoPackage *)packageForIdentifier:(NSString *)identifier
{
    if (identifier.length == 0) return nil;
    for (CYSileoSource *source in self.mSources) {
        for (CYSileoPackage *pkg in source.packages) {
            if ([pkg.identifier isEqualToString:identifier]) return pkg;
        }
    }
    return [self installedPackageForIdentifier:identifier];
}

- (nullable CYSileoPackage *)installedPackageForIdentifier:(NSString *)identifier
{
    if (identifier.length == 0) return nil;
    for (CYSileoPackage *pkg in self.mInstalled) {
        if ([pkg.identifier isEqualToString:identifier]) return pkg;
    }
    return nil;
}

- (nullable NSString *)installedVersionForIdentifier:(NSString *)identifier
{
    return [self installedPackageForIdentifier:identifier].version;
}

- (nullable NSDate *)installedDateForIdentifier:(NSString *)identifier
{
    NSDictionary *record = identifier.length ? self.installedRecords[identifier] : nil;
    id date = record[@"installedAt"];
    return [date isKindOfClass:NSDate.class] ? date : nil;
}

#pragma mark Persistence

- (NSString *)sourcesPlistPath
{
    return [CYManagerSupportDirectory() stringByAppendingPathComponent:@"sources.plist"];
}

- (NSString *)installedPlistPath
{
    return [CYManagerSupportDirectory() stringByAppendingPathComponent:@"installed.plist"];
}

- (NSString *)indexCachePathForURL:(NSString *)urlString
{
    return [CYManagerRepoCacheDirectory() stringByAppendingPathComponent:
            [CYSHA1Hex(urlString ?: @"") stringByAppendingString:@".index"]];
}

- (void)loadSourcesMetadata
{
    NSData *data = [NSData dataWithContentsOfFile:self.sourcesPlistPath options:0 error:NULL];
    if (data.length == 0) return;
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                          format:NULL
                                                           error:NULL];
    if (![plist isKindOfClass:NSArray.class]) return;
    for (id item in (NSArray *)plist) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        CYSileoSource *source = [CYSileoSource sourceFromMetadataDictionary:item];
        if (source.urlString.length == 0) continue;
        if ([self sourceForURLString:source.urlString]) continue;
        if (source.lastError.length == 0) source.lastError = nil;
        [self.mSources addObject:source];
    }
}

- (void)saveSourcesMetadata
{
    NSMutableArray<NSDictionary<NSString *, id> *> *items = [NSMutableArray array];
    for (CYSileoSource *source in self.mSources) [items addObject:[source metadataDictionary]];
    if (!CYEnsureDirectory(CYManagerSupportDirectory())) return;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:items
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:NULL];
    [data writeToFile:self.sourcesPlistPath atomically:YES];
}

- (void)loadCachedIndexes
{
    for (CYSileoSource *source in [self.mSources copy]) {
        NSString *urlString = [source.urlString copy];
        NSString *sourceName = [source.name copy];
        NSString *cachePath = [self indexCachePathForURL:urlString];
        __weak typeof(self) weakSelf = self;
        dispatch_async(self.workQueue, ^{
            NSData *data = [NSData dataWithContentsOfFile:cachePath options:0 error:NULL];
            if (data.length == 0) return;
            NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (text.length == 0 || ![text containsString:@"Package:"]) return;
            NSArray<CYSileoPackage *> *packages = CYParseIndex(text, urlString, sourceName ?: @"Repository");
            if (packages.count == 0) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                CYSileoStore *strongSelf = weakSelf;
                if (!strongSelf) return;
                for (CYSileoSource *s in strongSelf.mSources) {
                    if ([s.urlString isEqualToString:urlString]) {
                        s.packages = packages;
                        s.indexText = text;
                        s.cachedPackageCount = packages.count;
                        break;
                    }
                }
                [strongSelf postChange];
            });
        });
    }
}

- (void)saveInstalled
{
    if (!CYEnsureDirectory(CYManagerSupportDirectory())) return;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:self.installedRecords
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:NULL];
    [data writeToFile:self.installedPlistPath atomically:YES];
}

- (void)loadInstalled
{
    NSData *data = [NSData dataWithContentsOfFile:self.installedPlistPath options:0 error:NULL];
    if (data.length) {
        id plist = [NSPropertyListSerialization propertyListWithData:data
                                                             options:NSPropertyListImmutable
                                                              format:NULL
                                                               error:NULL];
        if ([plist isKindOfClass:NSDictionary.class]) {
            NSMutableDictionary *valid = [NSMutableDictionary dictionary];
            [(NSDictionary *)plist enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
                (void)stop;
                if ([key isKindOfClass:NSString.class] && [obj isKindOfClass:NSDictionary.class]) {
                    valid[key] = obj;
                }
            }];
            self.installedRecords = [valid copy];
        }
    }
    [self rebuildInstalledPackages];
}

- (CYSileoPackage *)packageFromRecord:(NSDictionary *)record identifier:(NSString *)identifier
{
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *fields = [record[@"fields"] isKindOfClass:NSDictionary.class] ? record[@"fields"] : @{};
    NSString *repoURL = [record[@"sourceURL"] isKindOfClass:NSString.class] ? record[@"sourceURL"] : @"";
    NSString *repoName = [record[@"repoName"] isKindOfClass:NSString.class] ? record[@"repoName"] : @"";
    CYSileoPackage *pkg = [CYSileoPackage packageFromFields:fields sourceURL:repoURL sourceName:repoName];
    if (!pkg) {
        NSMutableDictionary *patched = [fields mutableCopy] ?: [NSMutableDictionary dictionary];
        patched[@"Package"] = identifier;
        if (![patched[@"Name"] length]) patched[@"Name"] = CYTrimmed(record[@"name"]).length ? record[@"name"] : identifier;
        if (![patched[@"Version"] length]) patched[@"Version"] = CYTrimmed(record[@"version"]).length ? record[@"version"] : @"0";
        pkg = [CYSileoPackage packageFromFields:patched sourceURL:repoURL sourceName:repoName];
    }
    if (!pkg) return nil;
    if (CYTrimmed(record[@"name"]).length) pkg.name = record[@"name"];
    if (CYTrimmed(record[@"version"]).length) pkg.version = record[@"version"];
    pkg.repoName = repoName.length ? repoName : @"Installed";
    pkg.localImport = [record[@"localImport"] boolValue];
    if (pkg.localImport) {
        NSString *relative = CYTrimmed(record[@"debRelativeToDebs"]);
        if (relative.length) pkg.localDebPath = [CYManagerDebsDirectory() stringByAppendingPathComponent:relative];
    }
    // Presentation metadata captured from the repository index at install time.
    NSDictionary<NSString *, NSString *> *extraKeys = @{
        @"iconURLString": @"iconURLString",
        @"depictionURLString": @"depictionURLString",
        @"sileoDepictionURLString": @"sileoDepictionURLString",
        @"homepageURLString": @"homepageURLString",
    };
    [extraKeys enumerateKeysAndObjectsUsingBlock:^(NSString *recordKey, NSString *property, BOOL *stop) {
        (void)stop;
        NSString *value = CYTrimmed(record[recordKey]);
        if (value.length == 0) return;
        if ([pkg valueForKey:property] == nil || [[pkg valueForKey:property] length] == 0) {
            [pkg setValue:value forKey:property];
        }
    }];
    return pkg;
}

- (void)rebuildInstalledPackages
{
    NSMutableArray<CYSileoPackage *> *list = [NSMutableArray array];
    [self.installedRecords enumerateKeysAndObjectsUsingBlock:^(NSString *identifier, NSDictionary *record, BOOL *stop) {
        (void)stop;
        CYSileoPackage *pkg = [self packageFromRecord:record identifier:identifier];
        if (pkg) [list addObject:pkg];
    }];
    [list sortUsingComparator:^NSComparisonResult(CYSileoPackage *a, CYSileoPackage *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    self.mInstalled = [list copy];
}

- (void)postChange
{
    if (NSThread.isMainThread) {
        [[NSNotificationCenter defaultCenter] postNotificationName:CYSileoStoreDidChangeNotification object:self];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:CYSileoStoreDidChangeNotification object:self];
        });
    }
}

#pragma mark Networking (synchronous, call on workQueue only)

- (NSData *)fetchDataFromURL:(NSURL *)url
                    maxBytes:(unsigned long long)maxBytes
                     timeout:(NSTimeInterval)timeout
                       error:(NSError **)error
{
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        if (error) *error = CYMakeError(@"Only HTTPS addresses are supported.");
        return nil;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData
                                                       timeoutInterval:timeout];
    [request setValue:@"CyanideManager/2.1 (iPhone; iOS) Sileo-compatible" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"no-cache" forHTTPHeaderField:@"Cache-Control"];

    __block NSData *result = nil;
    __block NSError *resultError = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDownloadTask *task =
        [self.session downloadTaskWithRequest:request
                             completionHandler:^(NSURL *location, NSURLResponse *response, NSError *err) {
            @try {
                if (err) { resultError = err; return; }
                if (!location) { resultError = CYMakeError(@"The server returned no data."); return; }
                NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
                    ? ((NSHTTPURLResponse *)response).statusCode : 200;
                if (status < 200 || status >= 300) {
                    resultError = CYMakeError(status == 404 ? @"Not found (HTTP 404)."
                        : [NSString stringWithFormat:@"Server returned HTTP %ld.", (long)status]);
                    return;
                }
                NSNumber *size = nil;
                [location getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
                if (size && size.unsignedLongLongValue > maxBytes) {
                    resultError = CYMakeError(@"The response is larger than the allowed size.");
                    return;
                }
                NSError *readError = nil;
                NSData *data = [NSData dataWithContentsOfURL:location options:0 error:&readError];
                if (!data) { resultError = readError ?: CYMakeError(@"The response could not be read."); return; }
                if (data.length > maxBytes) {
                    resultError = CYMakeError(@"The response is larger than the allowed size.");
                    return;
                }
                result = data;
            } @finally {
                dispatch_semaphore_signal(sem);
            }
        }];
    [task resume];
    long waited = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((timeout + 20.0) * NSEC_PER_SEC)));
    if (waited != 0) {
        [task cancel];
        if (error) *error = CYMakeError(@"The request timed out.");
        return nil;
    }
    if (error && resultError) *error = resultError;
    return result;
}

- (BOOL)downloadURL:(NSURL *)url
             toPath:(NSString *)destinationPath
           maxBytes:(unsigned long long)maxBytes
            timeout:(NSTimeInterval)timeout
              error:(NSError **)error
{
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        if (error) *error = CYMakeError(@"Only HTTPS addresses are supported.");
        return NO;
    }
    if (!CYEnsureDirectory(destinationPath.stringByDeletingLastPathComponent)) {
        if (error) *error = CYMakeError(@"Could not create the download folder.");
        return NO;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData
                                                       timeoutInterval:30.0];
    [request setValue:@"CyanideManager/2.1 (iPhone; iOS) Sileo-compatible" forHTTPHeaderField:@"User-Agent"];

    __block NSError *resultError = nil;
    __block BOOL saved = NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDownloadTask *task =
        [self.session downloadTaskWithRequest:request
                             completionHandler:^(NSURL *location, NSURLResponse *response, NSError *err) {
            @try {
                if (err) { resultError = err; return; }
                if (!location) { resultError = CYMakeError(@"The server returned no data."); return; }
                NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
                    ? ((NSHTTPURLResponse *)response).statusCode : 200;
                if (status < 200 || status >= 300) {
                    resultError = CYMakeError(status == 404 ? @"Not found (HTTP 404)."
                        : [NSString stringWithFormat:@"Server returned HTTP %ld.", (long)status]);
                    return;
                }
                NSNumber *size = nil;
                [location getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
                if (!size || size.unsignedLongLongValue == 0) {
                    resultError = CYMakeError(@"The download is empty.");
                    return;
                }
                if (size.unsignedLongLongValue > maxBytes) {
                    resultError = CYMakeError(@"The file is larger than the allowed size.");
                    return;
                }
                NSFileManager *fm = NSFileManager.defaultManager;
                [fm removeItemAtPath:destinationPath error:NULL];
                NSError *moveError = nil;
                saved = [fm moveItemAtURL:location
                                    toURL:[NSURL fileURLWithPath:destinationPath]
                                    error:&moveError];
                if (!saved) resultError = moveError ?: CYMakeError(@"The downloaded file could not be saved.");
            } @finally {
                dispatch_semaphore_signal(sem);
            }
        }];
    [task resume];
    // The semaphore bounds the whole transfer; URLSession's own resource timeout
    // is longer so a slow-but-progressing package download is not cut short.
    long waited = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((timeout + 30.0) * NSEC_PER_SEC)));
    if (waited != 0) {
        [task cancel];
        if (error) *error = CYMakeError(@"The download timed out.");
        return NO;
    }
    if (!saved && error && resultError) *error = resultError;
    return saved;
}

#pragma mark Sources

- (void)addSourceWithURLString:(NSString *)urlString
                    completion:(void (^)(CYSileoSource * _Nullable, NSError * _Nullable))completion
{
    NSString *normalized = CYSileoNormalizeRepoURL(urlString);
    if (normalized.length == 0) {
        if (completion) completion(nil, CYMakeError(@"Enter a repository URL such as https://havoc.app"));
        return;
    }
    if (![normalized.lowercaseString hasPrefix:@"https://"]) {
        if (completion) completion(nil, CYMakeError(@"Only HTTPS repositories are supported."));
        return;
    }
    CYSileoSource *existing = [self sourceForURLString:normalized];
    if (existing) {
        [self refreshSource:existing completion:^(NSError *refreshError) {
            if (completion) completion(refreshError ? nil : existing, refreshError);
        }];
        return;
    }
    CYSileoSource *source = [CYSileoSource sourceWithURLString:normalized];
    [self.mSources addObject:source];
    [self saveSourcesMetadata];
    [self postChange];
    [self refreshSource:source completion:^(NSError *refreshError) {
        if (refreshError) {
            [self.mSources removeObjectIdenticalTo:source];
            [self saveSourcesMetadata];
            [self postChange];
            if (completion) completion(nil, refreshError);
        } else if (completion) {
            completion(source, nil);
        }
    }];
}

- (void)refreshSource:(CYSileoSource *)source completion:(void (^)(NSError * _Nullable))completion
{
    if (![source isKindOfClass:CYSileoSource.class] || source.urlString.length == 0) {
        if (completion) completion(CYMakeError(@"No repository address."));
        return;
    }
    if (source.isRefreshing) {
        if (completion) completion(nil);
        return;
    }
    source.isRefreshing = YES;
    source.lastError = nil;
    self.activeRefreshes += 1;
    [self postChange];

    NSString *base = [source.urlString copy];
    NSString *fallbackName = [source.name copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workQueue, ^{
        CYSileoStore *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSError *failure = nil;
        NSString *firstError = nil;
        NSDictionary<NSString *, NSString *> *release = nil;

        // Release is optional metadata (repository name, description, version).
        NSURL *releaseURL = [NSURL URLWithString:[base stringByAppendingString:@"/Release"]];
        NSData *releaseData = [strongSelf fetchDataFromURL:releaseURL maxBytes:2u * 1024u * 1024u timeout:15.0 error:NULL];
        if (releaseData.length) {
            NSString *text = [[NSString alloc] initWithData:releaseData encoding:NSUTF8StringEncoding];
            if (!text) text = [[NSString alloc] initWithData:releaseData encoding:NSISOLatin1StringEncoding];
            if (text.length) release = [CYSileoPackage fieldsFromControlText:text];
        }

        // Flat repositories keep Packages* at the root; dists repositories put
        // one index per component/architecture under dists/<dist>/.
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        for (NSString *file in @[@"Packages.xz", @"Packages.gz", @"Packages.bz2", @"Packages.zst", @"Packages"]) {
            [paths addObject:file];
        }
        for (NSString *dist in @[@"stable", @"ios"]) {
            for (NSString *arch in @[@"iphoneos-arm64", @"iphoneos-arm"]) {
                for (NSString *file in @[@"Packages.xz", @"Packages.gz", @"Packages.bz2", @"Packages"]) {
                    [paths addObject:[NSString stringWithFormat:@"dists/%@/main/binary-%@/%@", dist, arch, file]];
                }
            }
        }

        NSString *indexText = nil;
        NSString *indexName = nil;
        for (NSString *relative in paths) {
            NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@/%@", base, relative]];
            if (!url) continue;
            NSError *fetchError = nil;
            NSData *raw = [strongSelf fetchDataFromURL:url maxBytes:64u * 1024u * 1024u timeout:40.0 error:&fetchError];
            if (raw.length == 0) {
                if (firstError.length == 0 && fetchError.localizedDescription.length) firstError = fetchError.localizedDescription;
                continue;
            }
            NSError *decodeError = nil;
            NSString *text = CYDecodeIndexData(raw, &decodeError);
            if (text.length) {
                indexText = text;
                indexName = relative;
                break;
            }
            if (firstError.length == 0 && decodeError.localizedDescription.length) firstError = decodeError.localizedDescription;
        }

        NSArray<CYSileoPackage *> *packages = nil;
        NSString *resolvedName = nil;
        if (indexText.length == 0) {
            failure = CYMakeError(firstError.length ? firstError : @"No package index was found at this address.");
        } else {
            NSString *label = CYTrimmed(release[@"Label"]);
            NSString *origin = CYTrimmed(release[@"Origin"]);
            if (label.length) resolvedName = label;
            else if (origin.length) resolvedName = origin;
            packages = CYParseIndex(indexText, base, resolvedName ?: fallbackName);
            if (packages.count == 0) failure = CYMakeError(@"The package index is empty or could not be parsed.");
        }

        if (!failure && indexText.length) {
            NSString *cachePath = [strongSelf indexCachePathForURL:base];
            if (CYEnsureDirectory(cachePath.stringByDeletingLastPathComponent)) {
                [[indexText dataUsingEncoding:NSUTF8StringEncoding] writeToFile:cachePath atomically:YES];
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            source.isRefreshing = NO;
            if (strongSelf.activeRefreshes > 0) strongSelf.activeRefreshes -= 1;
            if (!failure) {
                if (resolvedName.length) source.name = resolvedName;
                NSString *desc = CYTrimmed(release[@"Description"]);
                if (desc.length) source.sourceDescription = desc;
                NSString *ver = CYTrimmed(release[@"Version"]);
                if (ver.length) source.version = ver;
                NSString *archs = CYTrimmed(release[@"Architectures"]);
                if (archs.length) source.architectures = archs;
                source.indexFileName = indexName ?: @"";
                source.packages = packages;
                source.indexText = indexText;
                source.cachedPackageCount = packages.count;
                source.lastRefreshed = [NSDate.date timeIntervalSince1970];
                source.lastError = nil;
            } else {
                source.lastError = failure.localizedDescription;
            }
            [strongSelf saveSourcesMetadata];
            [strongSelf postChange];
            if (completion) completion(failure);
        });
    });
}

- (void)refreshAllSourcesWithCompletion:(void (^)(NSUInteger, NSArray<NSString *> *))completion
{
    NSArray<CYSileoSource *> *snapshot = [self.mSources copy];
    if (snapshot.count == 0) {
        if (completion) completion(0, @[]);
        return;
    }
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t collectQueue = dispatch_queue_create("com.cyanide.manager.collect", DISPATCH_QUEUE_SERIAL);
    NSMutableArray<NSString *> *errors = [NSMutableArray array];
    __block NSUInteger succeeded = 0;
    for (CYSileoSource *source in snapshot) {
        dispatch_group_enter(group);
        [self refreshSource:source completion:^(NSError *error) {
            dispatch_sync(collectQueue, ^{
                if (error) {
                    [errors addObject:[NSString stringWithFormat:@"%@: %@", source.displayName, error.localizedDescription]];
                } else {
                    succeeded += 1;
                }
            });
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (completion) completion(succeeded, [errors copy]);
    });
}

- (void)removeSource:(CYSileoSource *)source
{
    if (!source) return;
    [self.mSources removeObjectIdenticalTo:source];
    NSString *cachePath = [self indexCachePathForURL:source.urlString];
    if (cachePath.length) [NSFileManager.defaultManager removeItemAtPath:cachePath error:NULL];
    [self saveSourcesMetadata];
    [self postChange];
}

#pragma mark Install / uninstall

- (void)installPackage:(CYSileoPackage *)package
              progress:(void (^)(NSString * _Nullable))progress
            completion:(void (^)(NSError * _Nullable))completion
{
    if (![package isKindOfClass:CYSileoPackage.class] || package.identifier.length == 0) {
        if (completion) completion(CYMakeError(@"This package has no identifier."));
        return;
    }
    NSString *identifier = [package.identifier copy];
    NSString *version = package.version.length ? [package.version copy] : @"0";
    NSString *displayName = package.name.length ? [package.name copy] : identifier;
    NSString *repoURL = [package.repoURLString copy] ?: @"";
    NSString *repoName = [package.repoName copy] ?: @"";
    BOOL local = package.localDebPath.length > 0;
    NSString *localSourcePath = [package.localDebPath copy];
    NSString *downloadURLString = [package.downloadURLString copy] ?: @"";
    NSString *expectedSHA256 = [package.sha256 copy] ?: @"";
    NSString *expectedSHA1 = [package.sha1 copy] ?: @"";
    NSString *expectedMD5 = [package.md5 copy] ?: @"";
    NSDictionary *indexFields = [package.rawFields copy] ?: @{};
    unsigned long long claimedSize = package.size;
    NSString *iconURLString = [package.iconURLString copy] ?: @"";
    NSString *depictionURLString = [package.depictionURLString copy] ?: @"";
    NSString *sileoDepictionURLString = [package.sileoDepictionURLString copy] ?: @"";
    NSString *homepageURLString = [package.homepageURLString copy] ?: @"";

    void (^emit)(NSString *) = ^(NSString *stage) {
        if (!progress) return;
        dispatch_async(dispatch_get_main_queue(), ^{ progress(stage); });
    };
    void (^finish)(NSError *) = ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(error); });
    };

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workQueue, ^{
        CYSileoStore *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSError *error = nil;
        NSString *debsDir = CYManagerDebsDirectory();
        NSString *safeID = CYSafeFileComponent(identifier);
        NSString *safeVersion = CYSafeFileComponent(version);
        if (!CYEnsureDirectory(debsDir)) {
            finish(CYMakeError(@"Could not create the package folder."));
            return;
        }

        NSString *debPath = nil;
        if (local) {
            if (!localSourcePath.length || ![fm fileExistsAtPath:localSourcePath]) {
                finish(CYMakeError(@"The imported .deb file is no longer available."));
                return;
            }
            if ([localSourcePath hasPrefix:[debsDir stringByAppendingString:@"/"]]) {
                debPath = localSourcePath;
            } else {
                debPath = [debsDir stringByAppendingPathComponent:
                           [NSString stringWithFormat:@"%@_%@.deb", safeID, safeVersion]];
                emit(@"Copying…");
                [fm removeItemAtPath:debPath error:NULL];
                if (![fm copyItemAtPath:localSourcePath toPath:debPath error:&error]) {
                    finish(error ?: CYMakeError(@"Could not copy the .deb file."));
                    return;
                }
            }
        } else {
            NSURL *url = [NSURL URLWithString:downloadURLString];
            if (!url) {
                finish(CYMakeError(@"This package has no download address."));
                return;
            }
            debPath = [debsDir stringByAppendingPathComponent:
                       [NSString stringWithFormat:@"%@_%@.deb", safeID, safeVersion]];
            emit(@"Downloading…");
            if (![strongSelf downloadURL:url toPath:debPath maxBytes:512ULL * 1024ULL * 1024ULL timeout:240.0 error:&error]) {
                finish(error ?: CYMakeError(@"The package could not be downloaded."));
                return;
            }
        }

        // Verify the strongest checksum the repository index provides.
        if (!local && (expectedSHA256.length || expectedSHA1.length || expectedMD5.length)) {
            emit(@"Verifying…");
            NSString *algorithm = nil, *expected = nil;
            if (expectedSHA256.length) { algorithm = @"sha256"; expected = expectedSHA256; }
            else if (expectedSHA1.length) { algorithm = @"sha1"; expected = expectedSHA1; }
            else { algorithm = @"md5"; expected = expectedMD5; }
            NSString *actual = CYFileDigestHex(debPath, algorithm);
            if (actual.length == 0 || [actual caseInsensitiveCompare:expected] != NSOrderedSame) {
                [fm removeItemAtPath:debPath error:NULL];
                finish(CYMakeError([NSString stringWithFormat:
                    @"The downloaded package failed its %@ checksum check.", algorithm.uppercaseString]));
                return;
            }
        }

        // Control metadata comes from inside the archive; repository packages
        // can fall back to the index stanza when the control archive is unusual.
        emit(@"Reading package…");
        NSError *controlError = nil;
        NSString *controlText = SBLDebControlText([NSURL fileURLWithPath:debPath], &controlError);
        NSDictionary<NSString *, NSString *> *fields = controlText.length
            ? [CYSileoPackage fieldsFromControlText:controlText] : nil;
        if (fields.count == 0) {
            if (local) {
                finish(controlError ?: CYMakeError(@"The .deb has no readable control file."));
                return;
            }
            fields = indexFields;
        }
        if ([fields[@"Package"] length] == 0 && indexFields[@"Package"]) {
            NSMutableDictionary *merged = [indexFields mutableCopy];
            [merged addEntriesFromDictionary:fields];
            fields = merged;
        }
        if (![fields isKindOfClass:NSDictionary.class] || [fields[@"Package"] length] == 0) {
            finish(CYMakeError(@"The package has no Package identifier."));
            return;
        }

        NSString *installedRoot = CYManagerInstalledDirectory();
        NSString *idDir = [installedRoot stringByAppendingPathComponent:safeID];
        NSString *versionDir = [idDir stringByAppendingPathComponent:safeVersion];
        NSString *payloadPath = [versionDir stringByAppendingPathComponent:@"Payload"];
        [fm removeItemAtPath:idDir error:NULL];
        if (!CYEnsureDirectory(versionDir)) {
            finish(CYMakeError(@"Could not create the install folder."));
            return;
        }
        emit(@"Extracting…");
        NSError *extractError = nil;
        if (!SBLExtractArchiveToDirectory([NSURL fileURLWithPath:debPath], payloadPath, &extractError)) {
            [fm removeItemAtPath:idDir error:NULL];
            finish(extractError ?: CYMakeError(@"The package could not be unpacked."));
            return;
        }

        CYSileoPackage *installed = [CYSileoPackage packageFromFields:fields sourceURL:repoURL sourceName:repoName];
        if (!installed) {
            [fm removeItemAtPath:idDir error:NULL];
            finish(CYMakeError(@"The package control file is invalid."));
            return;
        }
        installed.name = displayName.length ? displayName : installed.name;
        installed.version = version;
        installed.localImport = local;
        installed.localDebPath = local ? debPath : nil;
        if (claimedSize > 0) installed.size = claimedSize;
        else installed.size = [[fm attributesOfItemAtPath:debPath error:NULL][NSFileSize] unsignedLongLongValue];

        NSString *debRelative = CYRelativePathUnder(debsDir, debPath);
        NSDictionary *record = @{
            @"version": version,
            @"name": installed.name ?: identifier,
            @"sourceURL": repoURL,
            @"repoName": repoName,
            @"installedAt": [NSDate date],
            @"payloadRelativePath": [NSString stringWithFormat:@"Installed/%@/%@/Payload", safeID, safeVersion],
            @"debRelativeToDebs": debRelative,
            @"localImport": @(local),
            @"fields": fields,
            @"iconURLString": iconURLString,
            @"depictionURLString": depictionURLString,
            @"sileoDepictionURLString": sileoDepictionURLString,
            @"homepageURLString": homepageURLString,
        };

        dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableDictionary *records = [strongSelf.installedRecords mutableCopy] ?: [NSMutableDictionary dictionary];
            records[identifier] = record;
            strongSelf.installedRecords = [records copy];
            [strongSelf rebuildInstalledPackages];
            [strongSelf saveInstalled];
            [strongSelf postChange];
            if (completion) completion(nil);
        });
    });
}

- (NSString *)payloadPathForRecord:(NSDictionary *)record
{
    NSString *relative = CYTrimmed(record[@"payloadRelativePath"]);
    if (relative.length == 0) return nil;
    NSString *support = CYManagerSupportDirectory();
    NSString *path = [support stringByAppendingPathComponent:relative];
    // The stored relative path must stay inside the manager's support folder.
    if (![path hasPrefix:[support stringByAppendingString:@"/"]]) return nil;
    return path;
}

- (BOOL)uninstallPackageWithIdentifier:(NSString *)identifier error:(NSError **)error
{
    if (identifier.length == 0) {
        if (error) *error = CYMakeError(@"No package identifier.");
        return NO;
    }
    NSDictionary *record = self.installedRecords[identifier];
    if (!record) {
        if (error) *error = CYMakeError(@"This package is not installed.");
        return NO;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *payloadPath = [self payloadPathForRecord:record];
    if (payloadPath.length) {
        [fm removeItemAtPath:payloadPath.stringByDeletingLastPathComponent error:NULL];
        [fm removeItemAtPath:payloadPath.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent error:NULL];
    }
    NSMutableDictionary *records = [self.installedRecords mutableCopy] ?: [NSMutableDictionary dictionary];
    [records removeObjectForKey:identifier];
    self.installedRecords = [records copy];
    [self rebuildInstalledPackages];
    [self saveInstalled];
    [self postChange];
    return YES;
}

- (NSArray<NSDictionary<NSString *, id> *> *)installedFileEntriesForIdentifier:(NSString *)identifier
                                                                          error:(NSError **)error
{
    NSDictionary *record = identifier.length ? self.installedRecords[identifier] : nil;
    if (!record) {
        if (error) *error = CYMakeError(@"This package is not installed.");
        return nil;
    }
    NSString *payloadPath = [self payloadPathForRecord:record];
    if (payloadPath.length == 0) {
        if (error) *error = CYMakeError(@"The installed payload path is missing.");
        return nil;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:payloadPath isDirectory:&isDirectory] || !isDirectory) {
        if (error) *error = CYMakeError(@"The installed payload folder is missing.");
        return nil;
    }
    NSMutableArray<NSDictionary<NSString *, id> *> *entries = [NSMutableArray array];
    NSArray<NSURLResourceKey> *keys = @[NSURLIsRegularFileKey, NSURLFileSizeKey];
    NSDirectoryEnumerator<NSURL *> *enumerator =
        [fm enumeratorAtURL:[NSURL fileURLWithPath:payloadPath isDirectory:YES]
                 includingPropertiesForKeys:keys
                                    options:0
                               errorHandler:^BOOL(NSURL *url, NSError *err) {
        (void)url; (void)err;
        return YES;
    }];
    for (NSURL *fileURL in enumerator) {
        NSNumber *isRegular = nil;
        [fileURL getResourceValue:&isRegular forKey:NSURLIsRegularFileKey error:NULL];
        if (!isRegular.boolValue) continue;
        NSString *path = fileURL.path;
        if (path.length <= payloadPath.length + 1) continue;
        NSString *relative = [path substringFromIndex:payloadPath.length + 1];
        NSNumber *size = nil;
        [fileURL getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
        [entries addObject:@{ @"path": relative, @"size": size ?: @0 }];
    }
    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"path"] localizedStandardCompare:b[@"path"]];
    }];
    return entries;
}

#pragma mark Local import

- (void)prepareLocalDebAtURL:(NSURL *)url
                  completion:(void (^)(CYSileoPackage * _Nullable, NSError * _Nullable))completion
{
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL) {
        if (completion) completion(nil, CYMakeError(@"Only local .deb files can be imported."));
        return;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *sourcePath = [url.path copy];
    NSString *originalName = [url.lastPathComponent copy] ?: @"package.deb";
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workQueue, ^{
        CYSileoStore *strongSelf = weakSelf;
        if (!strongSelf) { if (scoped) [url stopAccessingSecurityScopedResource]; return; }
        NSFileManager *fm = NSFileManager.defaultManager;
        NSError *error = nil;
        NSString *importDir = [CYManagerDebsDirectory() stringByAppendingPathComponent:@"Imported"];
        NSString *baseName = CYSafeFileComponent(originalName);
        if (![baseName.lowercaseString hasSuffix:@".deb"]) baseName = [baseName stringByAppendingString:@".deb"];
        NSString *destination = nil;
        if (CYEnsureDirectory(importDir)) {
            destination = [importDir stringByAppendingPathComponent:
                           [NSString stringWithFormat:@"%lld_%@", (long long)([NSDate.date timeIntervalSince1970] * 1000.0), baseName]];
            [fm removeItemAtPath:destination error:NULL];
            if (![fm copyItemAtPath:sourcePath toPath:destination error:&error]) destination = nil;
        }
        if (scoped) [url stopAccessingSecurityScopedResource];
        if (destination.length == 0) {
            NSError *failure = error ?: CYMakeError(@"Could not copy the selected file.");
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, failure); });
            return;
        }

        NSError *controlError = nil;
        NSString *controlText = SBLDebControlText([NSURL fileURLWithPath:destination], &controlError);
        NSDictionary<NSString *, NSString *> *fields = controlText.length
            ? [CYSileoPackage fieldsFromControlText:controlText] : nil;
        CYSileoPackage *pkg = fields.count
            ? [CYSileoPackage packageFromFields:fields sourceURL:@"" sourceName:@"Local .deb"] : nil;
        if (!pkg) {
            [fm removeItemAtPath:destination error:NULL];
            NSError *failure = controlError ?: CYMakeError(@"This file is not a valid Debian package.");
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, failure); });
            return;
        }
        pkg.localImport = YES;
        pkg.localDebPath = destination;
        pkg.repoName = @"Local .deb";
        pkg.repoURLString = @"";
        pkg.size = [[fm attributesOfItemAtPath:destination error:NULL][NSFileSize] unsignedLongLongValue];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(pkg, nil); });
    });
}

@end
