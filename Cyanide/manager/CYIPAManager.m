//
//  CYIPAManager.m
//  Cyanide
//

#import "CYIPAManager.h"
#import "CYSileoStore.h"
#import <CommonCrypto/CommonDigest.h>
#import <zlib.h>

NSString * const CYIPAManagerDidChangeNotification = @"CYIPAManagerDidChangeNotification";

static NSString *CYIPAIconDirectory(void)
{
    return [CYManagerSupportDirectory() stringByAppendingPathComponent:@"IPAIcons"];
}

static NSError *CYIPAError(NSString *message)
{
    return [NSError errorWithDomain:@"com.cyanide.manager.ipa"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Unknown error"}];
}

static BOOL CYIPAMakeDirectory(NSString *path)
{
    if (path.length == 0) return NO;
    return [NSFileManager.defaultManager createDirectoryAtPath:path
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
}

static NSString *CYIPAString(id value)
{
    if ([value isKindOfClass:NSString.class]) return (NSString *)value;
    if ([value isKindOfClass:NSNumber.class]) return [(NSNumber *)value stringValue];
    return @"";
}

static NSString *CYIPASafeFileName(NSString *name)
{
    NSString *base = name.lastPathComponent ?: @"";   // also strips any path components
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < base.length && out.length < 120; i++) {
        unichar c = [base characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
            c == '.' || c == '-' || c == '_') {
            [out appendFormat:@"%C", c];
        } else if (c == ' ') {
            [out appendString:@"_"];
        }
    }
    NSString *clean = out.length ? out : @"app.ipa";
    if (![clean.lowercaseString hasSuffix:@".ipa"]) clean = [clean stringByAppendingString:@".ipa"];
    return clean;
}

static NSString *CYIPAUniqueFileName(NSString *directory, NSString *preferred)
{
    NSString *candidate = preferred;
    NSString *stem = preferred.stringByDeletingPathExtension;
    NSString *ext = preferred.pathExtension.length ? preferred.pathExtension : @"ipa";
    for (NSUInteger i = 2; i < 1000; i++) {
        if (![NSFileManager.defaultManager fileExistsAtPath:[directory stringByAppendingPathComponent:candidate]]) {
            return candidate;
        }
        candidate = [NSString stringWithFormat:@"%@-%lu.%@", stem, (unsigned long)i, ext];
    }
    return [NSString stringWithFormat:@"%@-%@.%@", stem, NSUUID.UUID.UUIDString, ext];
}

static NSString *CYIPASHA1(NSString *string)
{
    NSData *data = [string dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

#pragma mark - Minimal ZIP reader

static uint16_t cyipa_le16(const uint8_t *p)
{
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t cyipa_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

// Reads the ZIP central directory into name -> {method, compressedSize,
// uncompressedSize, localOffset}. ZIP64 archives are refused; no IPA produced
// by Xcode's packager needs them.
static NSDictionary<NSString *, NSDictionary *> *CYIPAZipDirectory(NSData *zip, NSError **error)
{
    const uint8_t *b = zip.bytes;
    NSUInteger length = zip.length;
    if (length < 22 || !b) {
        if (error) *error = CYIPAError(@"The file is not a ZIP archive.");
        return nil;
    }
    NSUInteger searchStart = length > 22 + 65535 ? length - 22 - 65535 : 0;
    NSInteger eocd = -1;
    for (NSInteger i = (NSInteger)length - 22; i >= (NSInteger)searchStart; i--) {
        if (b[i] == 0x50 && b[i + 1] == 0x4b && b[i + 2] == 0x05 && b[i + 3] == 0x06) {
            eocd = i;
            break;
        }
    }
    if (eocd < 0) {
        if (error) *error = CYIPAError(@"The file is not a ZIP archive.");
        return nil;
    }
    uint16_t entryCount = cyipa_le16(b + eocd + 10);
    uint32_t directorySize = cyipa_le32(b + eocd + 12);
    uint32_t directoryOffset = cyipa_le32(b + eocd + 16);
    if (entryCount == 0xFFFF || directorySize == 0xFFFFFFFFu || directoryOffset == 0xFFFFFFFFu) {
        if (error) *error = CYIPAError(@"ZIP64 archives are not supported.");
        return nil;
    }
    if ((uint64_t)directoryOffset + (uint64_t)directorySize > (uint64_t)length) {
        if (error) *error = CYIPAError(@"The ZIP directory is truncated.");
        return nil;
    }
    NSMutableDictionary<NSString *, NSDictionary *> *entries = [NSMutableDictionary dictionary];
    NSUInteger p = directoryOffset;
    for (uint16_t i = 0; i < entryCount; i++) {
        if (p + 46 > length || cyipa_le32(b + p) != 0x02014b50u) break;
        uint16_t method = cyipa_le16(b + p + 10);
        uint32_t compressedSize = cyipa_le32(b + p + 20);
        uint32_t uncompressedSize = cyipa_le32(b + p + 24);
        uint16_t nameLength = cyipa_le16(b + p + 28);
        uint16_t extraLength = cyipa_le16(b + p + 30);
        uint16_t commentLength = cyipa_le16(b + p + 32);
        uint32_t localOffset = cyipa_le32(b + p + 42);
        if (p + 46 + nameLength + extraLength + commentLength > length) break;
        NSString *name = [[NSString alloc] initWithBytes:b + p + 46
                                                  length:nameLength
                                                encoding:NSUTF8StringEncoding];
        if (name.length &&
            compressedSize != 0xFFFFFFFFu && uncompressedSize != 0xFFFFFFFFu && localOffset != 0xFFFFFFFFu) {
            entries[name] = @{
                @"method": @(method),
                @"compressedSize": @(compressedSize),
                @"uncompressedSize": @(uncompressedSize),
                @"localOffset": @(localOffset),
            };
        }
        p += (NSUInteger)46 + nameLength + extraLength + commentLength;
    }
    if (entries.count == 0) {
        if (error) *error = CYIPAError(@"The ZIP directory is empty or unreadable.");
        return nil;
    }
    return entries;
}

static NSData *CYIPAZipEntryData(NSData *zip, NSDictionary *entry, NSUInteger maxUncompressed, NSError **error)
{
    const uint8_t *b = zip.bytes;
    NSUInteger length = zip.length;
    uint64_t localOffset = [entry[@"localOffset"] unsignedLongLongValue];
    uint64_t compressedSize = [entry[@"compressedSize"] unsignedLongLongValue];
    uint64_t uncompressedSize = [entry[@"uncompressedSize"] unsignedLongLongValue];
    uint16_t method = (uint16_t)[entry[@"method"] unsignedShortValue];
    if (localOffset + 30 > length || cyipa_le32(b + localOffset) != 0x04034b50u) {
        if (error) *error = CYIPAError(@"The ZIP entry header is invalid.");
        return nil;
    }
    uint16_t nameLength = cyipa_le16(b + localOffset + 26);
    uint16_t extraLength = cyipa_le16(b + localOffset + 28);
    uint64_t dataStart = localOffset + 30 + nameLength + extraLength;
    if (dataStart > length || compressedSize > length - dataStart || compressedSize > 64u * 1024u * 1024u) {
        if (error) *error = CYIPAError(@"The ZIP entry is truncated.");
        return nil;
    }
    if (uncompressedSize > maxUncompressed) {
        if (error) *error = CYIPAError(@"The ZIP entry is larger than expected.");
        return nil;
    }
    const uint8_t *src = b + dataStart;
    if (method == 0) {
        if (compressedSize != uncompressedSize) {
            if (error) *error = CYIPAError(@"The ZIP entry sizes disagree.");
            return nil;
        }
        return [zip subdataWithRange:NSMakeRange((NSUInteger)dataStart, (NSUInteger)compressedSize)];
    }
    if (method != 8) {
        if (error) *error = CYIPAError(@"The ZIP entry uses an unsupported compression method.");
        return nil;
    }
    if (uncompressedSize == 0) return [NSData data];
    NSMutableData *out = [NSMutableData dataWithLength:(NSUInteger)uncompressedSize];
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in = (Bytef *)src;
    stream.avail_in = (uInt)compressedSize;
    stream.next_out = out.mutableBytes;
    stream.avail_out = (uInt)uncompressedSize;
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) {
        if (error) *error = CYIPAError(@"Could not initialize the ZIP decoder.");
        return nil;
    }
    int rc = inflate(&stream, Z_FINISH);
    NSUInteger produced = (NSUInteger)stream.total_out;
    inflateEnd(&stream);
    if (rc != Z_STREAM_END) {
        if (error) *error = CYIPAError(@"The ZIP entry could not be inflated.");
        return nil;
    }
    out.length = produced;
    return out;
}

#pragma mark - IPA parsing

// Parses one IPA at `path`: app metadata from Payload/<Name>.app/Info.plist and
// (when present) the largest AppIcon PNG directly inside the .app, cached in
// `iconDirectory`. Returns an item without fileName/fileSize set.
static CYIPAItem *CYIPAParseAtPath(NSString *path, NSString *iconDirectory, NSError **error)
{
    NSError *readError = nil;
    NSData *zip = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:&readError];
    if (!zip || zip.length < 22) {
        if (error) *error = readError ?: CYIPAError(@"The IPA could not be read.");
        return nil;
    }
    NSDictionary<NSString *, NSDictionary *> *entries = CYIPAZipDirectory(zip, error);
    if (!entries) return nil;

    NSString *appDirectoryName = nil;
    NSString *infoEntryName = nil;
    for (NSString *name in entries) {
        NSArray<NSString *> *parts = [name componentsSeparatedByString:@"/"];
        if (parts.count == 3 && [parts[0] isEqualToString:@"Payload"] &&
            [parts[1] hasSuffix:@".app"] && [parts[2] isEqualToString:@"Info.plist"]) {
            appDirectoryName = parts[1];
            infoEntryName = name;
            break;
        }
    }
    if (!infoEntryName) {
        if (error) *error = CYIPAError(@"This IPA does not contain Payload/<App>.app/Info.plist.");
        return nil;
    }
    NSData *infoData = CYIPAZipEntryData(zip, entries[infoEntryName], 8u * 1024u * 1024u, error);
    if (!infoData) return nil;
    id plist = [NSPropertyListSerialization propertyListWithData:infoData
                                                         options:NSPropertyListImmutable
                                                          format:NULL
                                                           error:NULL];
    if (![plist isKindOfClass:NSDictionary.class]) {
        if (error) *error = CYIPAError(@"The app's Info.plist could not be parsed.");
        return nil;
    }
    NSDictionary *info = (NSDictionary *)plist;
    NSString *bundleID = CYIPAString(info[@"CFBundleIdentifier"]);
    NSString *executable = CYIPAString(info[@"CFBundleExecutable"]);
    if (bundleID.length == 0 && executable.length == 0) {
        if (error) *error = CYIPAError(@"The Info.plist has no app identifier.");
        return nil;
    }

    CYIPAItem *item = [[CYIPAItem alloc] init];
    NSString *displayName = CYIPAString(info[@"CFBundleDisplayName"]);
    if (displayName.length == 0) displayName = CYIPAString(info[@"CFBundleName"]);
    if (displayName.length == 0) displayName = [appDirectoryName stringByDeletingPathExtension];
    item.displayName = displayName.length ? displayName : (bundleID.length ? bundleID : @"App");
    item.bundleIdentifier = bundleID;
    item.appExecutable = executable;
    item.version = CYIPAString(info[@"CFBundleShortVersionString"]);
    if (item.version.length == 0) item.version = CYIPAString(info[@"CFBundleVersion"]);
    item.buildNumber = CYIPAString(info[@"CFBundleVersion"]);
    item.minimumOSVersion = CYIPAString(info[@"MinimumOSVersion"]);
    item.importedAt = [NSDate date];
    item.iconFileName = @"";

    // Best AppIcon PNG stored directly inside the .app bundle.
    NSString *appPrefix = [NSString stringWithFormat:@"Payload/%@/", appDirectoryName];
    NSString *bestName = nil;
    long long bestScore = -1;
    unsigned long long bestSize = 0;
    for (NSString *name in entries) {
        if (![name hasPrefix:appPrefix]) continue;
        NSString *relative = [name substringFromIndex:appPrefix.length];
        if ([relative containsString:@"/"]) continue;
        NSString *lower = relative.lowercaseString;
        if (![lower hasSuffix:@".png"] || ![lower containsString:@"appicon"]) continue;
        if ([lower containsString:@"~ipad"]) continue;
        NSDictionary *entry = entries[name];
        unsigned long long size = [entry[@"uncompressedSize"] unsignedLongLongValue];
        if (size == 0 || size > 4u * 1024u * 1024u) continue;
        long long score = 10;
        if ([lower containsString:@"60x60@3x"]) score = 100;
        else if ([lower containsString:@"60x60@2x"]) score = 90;
        else if ([lower containsString:@"@3x"]) score = 80;
        else if ([lower containsString:@"@2x"]) score = 70;
        if (score > bestScore || (score == bestScore && size > bestSize)) {
            bestScore = score;
            bestSize = size;
            bestName = name;
        }
    }
    if (bestName && iconDirectory.length && CYIPAMakeDirectory(iconDirectory)) {
        NSData *iconData = CYIPAZipEntryData(zip, entries[bestName], 4u * 1024u * 1024u, NULL);
        if (iconData.length) {
            NSString *iconName = [CYIPASHA1([NSString stringWithFormat:@"%@|%@|%@", bundleID, item.version, bestName])
                                  stringByAppendingString:@".png"];
            NSString *iconPath = [iconDirectory stringByAppendingPathComponent:iconName];
            if ([iconData writeToFile:iconPath atomically:YES]) item.iconFileName = iconName;
        }
    }
    return item;
}

#pragma mark - CYIPAItem

@implementation CYIPAItem

- (NSString *)filePath
{
    if (self.fileName.length == 0) return @"";
    return [CYManagerIPAsDirectory() stringByAppendingPathComponent:self.fileName];
}

- (NSString *)iconPath
{
    if (self.iconFileName.length == 0) return @"";
    return [CYIPAIconDirectory() stringByAppendingPathComponent:self.iconFileName];
}

- (NSDictionary<NSString *, id> *)dictionaryRepresentation
{
    return @{
        @"fileName": self.fileName ?: @"",
        @"displayName": self.displayName ?: @"",
        @"bundleIdentifier": self.bundleIdentifier ?: @"",
        @"version": self.version ?: @"",
        @"buildNumber": self.buildNumber ?: @"",
        @"minimumOSVersion": self.minimumOSVersion ?: @"",
        @"appExecutable": self.appExecutable ?: @"",
        @"fileSize": @(self.fileSize),
        @"importedAt": self.importedAt ?: [NSDate date],
        @"iconFileName": self.iconFileName ?: @"",
    };
}

+ (instancetype)itemFromDictionary:(NSDictionary *)dict
{
    CYIPAItem *item = [[CYIPAItem alloc] init];
    if (![dict isKindOfClass:NSDictionary.class]) return item;
    item.fileName = CYIPAString(dict[@"fileName"]);
    item.displayName = CYIPAString(dict[@"displayName"]);
    item.bundleIdentifier = CYIPAString(dict[@"bundleIdentifier"]);
    item.version = CYIPAString(dict[@"version"]);
    item.buildNumber = CYIPAString(dict[@"buildNumber"]);
    item.minimumOSVersion = CYIPAString(dict[@"minimumOSVersion"]);
    item.appExecutable = CYIPAString(dict[@"appExecutable"]);
    item.fileSize = [dict[@"fileSize"] isKindOfClass:NSNumber.class] ? [dict[@"fileSize"] unsignedLongLongValue] : 0;
    item.importedAt = [dict[@"importedAt"] isKindOfClass:NSDate.class] ? dict[@"importedAt"] : [NSDate date];
    item.iconFileName = CYIPAString(dict[@"iconFileName"]);
    if (item.displayName.length == 0) item.displayName = item.fileName.length ? item.fileName : @"App";
    return item;
}

@end

#pragma mark - CYIPAManager

@interface CYIPAManager ()
@property (nonatomic, copy) NSArray<CYIPAItem *> *mItems;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) dispatch_queue_t workQueue;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *iconCache;
@end

@implementation CYIPAManager

+ (instancetype)sharedManager
{
    static CYIPAManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ manager = [[CYIPAManager alloc] init]; });
    return manager;
}

- (instancetype)init
{
    if ((self = [super init])) {
        _mItems = @[];
        _iconCache = [[NSCache alloc] init];
        _workQueue = dispatch_queue_create("com.cyanide.manager.ipa", DISPATCH_QUEUE_SERIAL);

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.URLCache = nil;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        cfg.timeoutIntervalForRequest = 30.0;
        cfg.timeoutIntervalForResource = 300.0;
        _session = [NSURLSession sessionWithConfiguration:cfg];

        [self loadItems];
        [self rescanLibrary];
    }
    return self;
}

- (NSArray<CYIPAItem *> *)items
{
    return self.mItems;
}

- (NSString *)metadataPath
{
    return [CYManagerSupportDirectory() stringByAppendingPathComponent:@"ipas.plist"];
}

- (void)loadItems
{
    NSData *data = [NSData dataWithContentsOfFile:self.metadataPath options:0 error:NULL];
    if (data.length == 0) return;
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                          format:NULL
                                                           error:NULL];
    if (![plist isKindOfClass:NSArray.class]) return;
    NSMutableArray<CYIPAItem *> *items = [NSMutableArray array];
    BOOL pruned = NO;
    for (id raw in (NSArray *)plist) {
        CYIPAItem *item = [CYIPAItem itemFromDictionary:raw];
        if (item.fileName.length == 0) { pruned = YES; continue; }
        if (![NSFileManager.defaultManager fileExistsAtPath:item.filePath]) { pruned = YES; continue; }
        [items addObject:item];
    }
    [self sortItems:items];
    self.mItems = [items copy];
    if (pruned) [self saveItems];
}

- (void)sortItems:(NSMutableArray<CYIPAItem *> *)items
{
    [items sortUsingComparator:^NSComparisonResult(CYIPAItem *a, CYIPAItem *b) {
        NSComparisonResult r = [a.displayName localizedCaseInsensitiveCompare:b.displayName];
        if (r != NSOrderedSame) return r;
        return [a.fileName localizedCaseInsensitiveCompare:b.fileName];
    }];
}

- (void)saveItems
{
    if (!CYIPAMakeDirectory(CYManagerSupportDirectory())) return;
    NSMutableArray<NSDictionary<NSString *, id> *> *array = [NSMutableArray array];
    for (CYIPAItem *item in self.mItems) [array addObject:[item dictionaryRepresentation]];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:array
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:NULL];
    [data writeToFile:self.metadataPath atomically:YES];
}

- (void)postChange
{
    if (NSThread.isMainThread) {
        [[NSNotificationCenter defaultCenter] postNotificationName:CYIPAManagerDidChangeNotification object:self];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:CYIPAManagerDidChangeNotification object:self];
        });
    }
}

// Adds or replaces `item` (matched by fileName) on the main thread.
- (void)commitItem:(CYIPAItem *)item
{
    NSMutableArray<CYIPAItem *> *items = [self.mItems mutableCopy] ?: [NSMutableArray array];
    [items filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CYIPAItem *candidate, NSDictionary *bindings) {
        (void)bindings;
        return ![candidate.fileName isEqualToString:item.fileName];
    }]];
    [items addObject:item];
    [self sortItems:items];
    self.mItems = [items copy];
    [self saveItems];
    [self postChange];
}

- (void)importIPAAtURL:(NSURL *)url
              progress:(void (^)(NSString * _Nullable))progress
            completion:(void (^)(CYIPAItem * _Nullable, NSError * _Nullable))completion
{
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL) {
        if (completion) completion(nil, CYIPAError(@"Only local .ipa files can be imported."));
        return;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *sourcePath = [url.path copy];
    NSString *originalName = [url.lastPathComponent copy] ?: @"app.ipa";
    __weak typeof(self) weakSelf = self;

    dispatch_async(self.workQueue, ^{
        CYIPAManager *strongSelf = weakSelf;
        if (!strongSelf) { if (scoped) [url stopAccessingSecurityScopedResource]; return; }
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *ipasDir = CYManagerIPAsDirectory();
        if (!CYIPAMakeDirectory(ipasDir)) {
            if (scoped) [url stopAccessingSecurityScopedResource];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, CYIPAError(@"Could not create the IPA folder."));
            });
            return;
        }
        BOOL inside = [sourcePath hasPrefix:[ipasDir stringByAppendingString:@"/"]];
        NSString *destinationPath = sourcePath;
        NSString *destinationName = originalName;
        if (!inside) {
            destinationName = CYIPAUniqueFileName(ipasDir, CYIPASafeFileName(originalName));
            destinationPath = [ipasDir stringByAppendingPathComponent:destinationName];
            NSError *copyError = nil;
            BOOL copied = [fm copyItemAtPath:sourcePath toPath:destinationPath error:&copyError];
            if (scoped) [url stopAccessingSecurityScopedResource];
            if (!copied) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(nil, copyError ?: CYIPAError(@"Could not copy the IPA."));
                });
                return;
            }
        } else if (scoped) {
            [url stopAccessingSecurityScopedResource];
        }

        NSError *parseError = nil;
        CYIPAItem *item = CYIPAParseAtPath(destinationPath, CYIPAIconDirectory(), &parseError);
        if (!item) {
            if (!inside) [fm removeItemAtPath:destinationPath error:NULL];
            NSError *failure = parseError ?: CYIPAError(@"This file is not a valid IPA.");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, failure);
            });
            return;
        }
        item.fileName = destinationName;
        item.fileSize = [[fm attributesOfItemAtPath:destinationPath error:NULL][NSFileSize] unsignedLongLongValue];

        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf commitItem:item];
            if (completion) completion(item, nil);
        });
    });
}

- (BOOL)deleteItem:(CYIPAItem *)item error:(NSError **)error
{
    if (!item) {
        if (error) *error = CYIPAError(@"No IPA selected.");
        return NO;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL insideIPAs = [item.filePath hasPrefix:[CYManagerIPAsDirectory() stringByAppendingString:@"/"]];
    if (item.filePath.length && insideIPAs) [fm removeItemAtPath:item.filePath error:NULL];
    NSString *iconPath = item.iconPath;
    if (iconPath.length && [iconPath hasPrefix:[CYIPAIconDirectory() stringByAppendingString:@"/"]]) {
        [fm removeItemAtPath:iconPath error:NULL];
    }
    NSMutableArray<CYIPAItem *> *items = [self.mItems mutableCopy] ?: [NSMutableArray array];
    [items filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CYIPAItem *candidate, NSDictionary *bindings) {
        (void)bindings;
        return ![candidate.fileName isEqualToString:item.fileName];
    }]];
    self.mItems = [items copy];
    [self saveItems];
    [self postChange];
    return YES;
}

- (void)rescanLibrary
{
    NSMutableSet<NSString *> *known = [NSMutableSet set];
    for (CYIPAItem *item in self.mItems) [known addObject:item.fileName];
    __weak typeof(self) weakSelf = self;

    dispatch_async(self.workQueue, ^{
        CYIPAManager *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *ipasDir = CYManagerIPAsDirectory();
        if (!CYIPAMakeDirectory(ipasDir)) return;
        NSArray<NSString *> *names = [fm contentsOfDirectoryAtPath:ipasDir error:NULL] ?: @[];
        NSMutableArray<CYIPAItem *> *discovered = [NSMutableArray array];
        for (NSString *name in names) {
            if ([name hasPrefix:@"."] || ![name.pathExtension.lowercaseString isEqualToString:@"ipa"]) continue;
            if ([known containsObject:name]) continue;
            NSString *path = [ipasDir stringByAppendingPathComponent:name];
            CYIPAItem *item = CYIPAParseAtPath(path, CYIPAIconDirectory(), NULL);
            if (!item) continue;
            item.fileName = name;
            item.fileSize = [[fm attributesOfItemAtPath:path error:NULL][NSFileSize] unsignedLongLongValue];
            [discovered addObject:item];
        }
        if (discovered.count == 0) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL changed = NO;
            NSMutableArray<CYIPAItem *> *items = [strongSelf.mItems mutableCopy] ?: [NSMutableArray array];
            for (CYIPAItem *item in discovered) {
                BOOL exists = NO;
                for (CYIPAItem *existing in items) {
                    if ([existing.fileName isEqualToString:item.fileName]) { exists = YES; break; }
                }
                if (!exists) { [items addObject:item]; changed = YES; }
            }
            if (!changed) return;
            [strongSelf sortItems:items];
            strongSelf.mItems = [items copy];
            [strongSelf saveItems];
            [strongSelf postChange];
        });
    });
}

#pragma mark IPA download

- (void)downloadIPAFromURLString:(NSString *)urlString
                        progress:(void (^)(NSString * _Nullable))progress
                      completion:(void (^)(CYIPAItem * _Nullable, NSError * _Nullable))completion
{
    NSString *raw = [urlString isKindOfClass:NSString.class]
        ? [urlString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
    if (raw.length && ![raw.lowercaseString containsString:@"://"]) raw = [@"https://" stringByAppendingString:raw];
    NSURLComponents *components = raw.length ? [NSURLComponents componentsWithString:raw] : nil;
    NSURL *url = components.URL;
    if (!url || ![components.scheme.lowercaseString isEqualToString:@"https"] || components.host.length == 0) {
        if (completion) completion(nil, CYIPAError(@"Enter an HTTPS link that points directly to an .ipa file."));
        return;
    }
    NSString *suggested = url.lastPathComponent.length ? url.lastPathComponent : [components.host stringByAppendingString:@".ipa"];
    void (^emit)(NSString *) = ^(NSString *stage) {
        if (!progress) return;
        dispatch_async(dispatch_get_main_queue(), ^{ progress(stage); });
    };
    __weak typeof(self) weakSelf = self;

    dispatch_async(self.workQueue, ^{
        CYIPAManager *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *ipasDir = CYManagerIPAsDirectory();
        if (!CYIPAMakeDirectory(ipasDir)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, CYIPAError(@"Could not create the IPA folder."));
            });
            return;
        }
        NSString *temporaryName = [NSString stringWithFormat:@".download-%@.ipa", NSUUID.UUID.UUIDString];
        NSString *temporaryPath = [ipasDir stringByAppendingPathComponent:temporaryName];

        emit(@"Downloading…");
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                               cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData
                                                           timeoutInterval:30.0];
        [request setValue:@"CyanideManager/2.1 (iPhone; iOS)" forHTTPHeaderField:@"User-Agent"];
        __block NSError *downloadError = nil;
        __block BOOL saved = NO;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        NSURLSessionDownloadTask *task =
            [strongSelf.session downloadTaskWithRequest:request
                                      completionHandler:^(NSURL *location, NSURLResponse *response, NSError *err) {
                @try {
                    if (err) { downloadError = err; return; }
                    if (!location) { downloadError = CYIPAError(@"The server returned no data."); return; }
                    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
                        ? ((NSHTTPURLResponse *)response).statusCode : 200;
                    if (status < 200 || status >= 300) {
                        downloadError = CYIPAError([NSString stringWithFormat:@"Server returned HTTP %ld.", (long)status]);
                        return;
                    }
                    NSNumber *size = nil;
                    [location getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
                    if (!size || size.unsignedLongLongValue == 0) {
                        downloadError = CYIPAError(@"The download is empty.");
                        return;
                    }
                    if (size.unsignedLongLongValue > 1536ULL * 1024ULL * 1024ULL) {
                        downloadError = CYIPAError(@"The IPA is larger than 1.5 GB.");
                        return;
                    }
                    NSError *moveError = nil;
                    saved = [fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:temporaryPath] error:&moveError];
                    if (!saved) downloadError = moveError ?: CYIPAError(@"The IPA could not be saved.");
                } @finally {
                    dispatch_semaphore_signal(sem);
                }
            }];
        [task resume];
        long waited = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(330.0 * NSEC_PER_SEC)));
        if (waited != 0) {
            [task cancel];
            [fm removeItemAtPath:temporaryPath error:NULL];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, CYIPAError(@"The download timed out."));
            });
            return;
        }
        if (!saved) {
            [fm removeItemAtPath:temporaryPath error:NULL];
            NSError *failure = downloadError ?: CYIPAError(@"The IPA could not be downloaded.");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, failure);
            });
            return;
        }

        emit(@"Reading app information…");
        NSError *parseError = nil;
        CYIPAItem *item = CYIPAParseAtPath(temporaryPath, CYIPAIconDirectory(), &parseError);
        if (!item) {
            [fm removeItemAtPath:temporaryPath error:NULL];
            NSError *failure = parseError ?: CYIPAError(@"The downloaded file is not a valid IPA.");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, failure);
            });
            return;
        }
        NSString *finalName = CYIPAUniqueFileName(ipasDir, CYIPASafeFileName(suggested));
        NSString *finalPath = [ipasDir stringByAppendingPathComponent:finalName];
        if (![fm moveItemAtPath:temporaryPath toPath:finalPath error:NULL]) {
            [fm removeItemAtPath:temporaryPath error:NULL];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, CYIPAError(@"The downloaded IPA could not be stored."));
            });
            return;
        }
        item.fileName = finalName;
        item.fileSize = [[fm attributesOfItemAtPath:finalPath error:NULL][NSFileSize] unsignedLongLongValue];

        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf commitItem:item];
            if (completion) completion(item, nil);
        });
    });
}

#pragma mark Icons

- (nullable UIImage *)iconForItem:(CYIPAItem *)item
{
    NSString *path = item.iconPath;
    if (path.length == 0) return nil;
    UIImage *cached = [self.iconCache objectForKey:path];
    if (cached) return cached;
    UIImage *image = [UIImage imageWithContentsOfFile:path];
    if (image) [self.iconCache setObject:image forKey:path];
    return image;
}

@end
