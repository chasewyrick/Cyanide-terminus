//
//  CYSileoModels.m
//  Cyanide
//

#import "CYSileoModels.h"
#import <ctype.h>
#import <stdlib.h>

static NSString *CYSafeString(id value)
{
    return [value isKindOfClass:NSString.class] ? (NSString *)value : @"";
}

// Resolves a Filename / Icon value from a Packages stanza against the
// repository base URL. Handles absolute URLs, "./debs/x.deb", "debs/x.deb"
// and "/debs/x.deb", and percent-encodes characters a URL cannot carry raw.
static NSString *CYResolveRepoReference(NSString *base, NSString *reference)
{
    NSString *ref = [CYSafeString(reference) stringByTrimmingCharactersInSet:
                     NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (ref.length == 0) return @"";
    if ([ref.lowercaseString hasPrefix:@"https://"] || [ref.lowercaseString hasPrefix:@"http://"]) {
        return ref;
    }
    NSString *b = [CYSafeString(base) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    while ([b hasSuffix:@"/"]) b = [b substringToIndex:b.length - 1];
    while ([ref hasPrefix:@"./"]) ref = [ref substringFromIndex:2];
    while ([ref hasPrefix:@"/"]) ref = [ref substringFromIndex:1];
    if (b.length == 0) return ref;
    NSString *joined = [NSString stringWithFormat:@"%@/%@", b, ref];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%"];
    return [joined stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: joined;
}

// dpkg's character order for non-digit runs: '~' sorts before everything
// (including the end of the string), letters sort in ASCII order, and any
// other punctuation sorts after letters.
static int CYVersionCharOrder(int c)
{
    if (isdigit(c)) return 0;
    if (isalpha(c)) return c;
    if (c == '~') return -1;
    if (c != 0) return c + 256;
    return 0;
}

static int CYVersionRevCmp(const char *a, const char *b)
{
    if (!a) a = "";
    if (!b) b = "";
    while (*a || *b) {
        int firstDiff = 0;
        while ((*a && !isdigit((unsigned char)*a)) || (*b && !isdigit((unsigned char)*b))) {
            int ac = CYVersionCharOrder((unsigned char)*a);
            int bc = CYVersionCharOrder((unsigned char)*b);
            if (ac != bc) return ac - bc;
            if (*a) a++;
            if (*b) b++;
        }
        while (*a == '0') a++;
        while (*b == '0') b++;
        while (isdigit((unsigned char)*a) && isdigit((unsigned char)*b)) {
            if (!firstDiff) firstDiff = (unsigned char)*a - (unsigned char)*b;
            a++;
            b++;
        }
        if (isdigit((unsigned char)*a)) return 1;
        if (isdigit((unsigned char)*b)) return -1;
        if (firstDiff) return firstDiff;
    }
    return 0;
}

NSComparisonResult CYSileoCompareVersions(NSString *a, NSString *b)
{
    if (![a isKindOfClass:NSString.class]) a = @"";
    if (![b isKindOfClass:NSString.class]) b = @"";
    if ([a isEqualToString:b]) return NSOrderedSame;

    const char *sa = a.UTF8String ?: "";
    const char *sb = b.UTF8String ?: "";

    // Epoch: leading decimal digits followed by ':'.
    unsigned long long ea = 0, eb = 0;
    const char *pa = sa, *pb = sb;
    {
        const char *c = sa;
        while (isdigit((unsigned char)*c)) c++;
        if (*c == ':') {
            ea = strtoull(sa, NULL, 10);
            pa = c + 1;
        }
    }
    {
        const char *c = sb;
        while (isdigit((unsigned char)*c)) c++;
        if (*c == ':') {
            eb = strtoull(sb, NULL, 10);
            pb = c + 1;
        }
    }
    if (ea != eb) return ea < eb ? NSOrderedAscending : NSOrderedDescending;

    // Split each remainder into upstream and optional -revision at the LAST '-'.
    NSString *restA = [NSString stringWithUTF8String:pa] ?: @"";
    NSString *restB = [NSString stringWithUTF8String:pb] ?: @"";
    NSString *upA = restA, *revA = @"";
    NSString *upB = restB, *revB = @"";
    NSRange dashA = [restA rangeOfString:@"-" options:NSBackwardsSearch];
    if (dashA.location != NSNotFound) {
        upA = [restA substringToIndex:dashA.location];
        revA = [restA substringFromIndex:dashA.location + 1];
    }
    NSRange dashB = [restB rangeOfString:@"-" options:NSBackwardsSearch];
    if (dashB.location != NSNotFound) {
        upB = [restB substringToIndex:dashB.location];
        revB = [restB substringFromIndex:dashB.location + 1];
    }

    int up = CYVersionRevCmp(upA.UTF8String, upB.UTF8String);
    if (up != 0) return up < 0 ? NSOrderedAscending : NSOrderedDescending;
    int rev = CYVersionRevCmp(revA.UTF8String, revB.UTF8String);
    if (rev != 0) return rev < 0 ? NSOrderedAscending : NSOrderedDescending;
    return NSOrderedSame;
}

NSString *CYSileoNormalizeRepoURL(NSString *input)
{
    NSString *raw = [CYSafeString(input) stringByTrimmingCharactersInSet:
                     NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (raw.length == 0) return @"";
    if (![raw.lowercaseString containsString:@"://"]) raw = [@"https://" stringByAppendingString:raw];
    NSURLComponents *c = [NSURLComponents componentsWithString:raw];
    if (!c || c.host.length == 0) return @"";
    NSString *scheme = c.scheme.lowercaseString;
    if (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"]) return @"";
    c.scheme = scheme;
    c.query = nil;
    c.fragment = nil;
    c.user = nil;
    c.password = nil;
    NSString *path = c.path ?: @"";
    while (path.length > 1 && [path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    if ([path isEqualToString:@"/"]) path = @"";
    c.path = path;
    NSURL *url = c.URL;
    if (!url) return @"";
    NSString *s = url.absoluteString;
    while ([s hasSuffix:@"/"]) s = [s substringToIndex:s.length - 1];
    return s;
}

@implementation CYSileoPackage

+ (NSDictionary<NSString *, NSString *> *)fieldsFromControlText:(NSString *)text
{
    NSMutableDictionary<NSString *, NSString *> *fields = [NSMutableDictionary dictionary];
    if (![text isKindOfClass:NSString.class] || text.length == 0) return fields;
    NSString *normalized = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    normalized = [normalized stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];

    NSString *currentKey = nil;
    NSMutableArray<NSString *> *currentLines = nil;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];

    void (^finish)(void) = ^{
        if (currentKey.length == 0 || !currentLines) return;
        NSMutableArray<NSString *> *clean = [NSMutableArray arrayWithCapacity:currentLines.count];
        for (NSString *l in currentLines) {
            [clean addObject:[l isEqualToString:@"."] ? @"" : l];
        }
        fields[currentKey] = [clean componentsJoinedByString:@"\n"];
    };

    for (NSString *line in [normalized componentsSeparatedByString:@"\n"]) {
        if (line.length == 0) {
            // A blank line ends the stanza. Stop once fields were collected so
            // a whole Packages index accidentally passed here yields its first
            // stanza rather than merging them.
            if (fields.count > 0 || currentKey != nil) {
                finish();
                break;
            }
            continue;
        }
        BOOL continuation = [line hasPrefix:@" "] || [line hasPrefix:@"\t"];
        if (continuation && currentKey != nil) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:ws];
            [currentLines addObject:trimmed];
            continue;
        }
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        finish();
        currentKey = [[line substringToIndex:colon.location] stringByTrimmingCharactersInSet:ws];
        NSString *value = [[line substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:ws];
        currentLines = [NSMutableArray arrayWithObject:value ?: @""];
    }
    finish();
    return fields;
}

+ (nullable instancetype)packageFromFields:(NSDictionary<NSString *, NSString *> *)fields
                                 sourceURL:(NSString *)sourceURL
                                sourceName:(NSString *)sourceName
{
    if (![fields isKindOfClass:NSDictionary.class]) return nil;
    NSString *identifier = [CYSafeString(fields[@"Package"]) stringByTrimmingCharactersInSet:
                            NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (identifier.length == 0) return nil;

    CYSileoPackage *p = [[CYSileoPackage alloc] init];
    p.rawFields = [fields copy];
    p.identifier = identifier;
    NSString *name = CYSafeString(fields[@"Name"]);
    p.name = name.length ? name : identifier;
    NSString *version = CYSafeString(fields[@"Version"]);
    p.version = version.length ? version : @"0";
    p.architecture = CYSafeString(fields[@"Architecture"]);
    p.author = CYSafeString(fields[@"Author"]);
    p.maintainer = CYSafeString(fields[@"Maintainer"]);
    if (p.author.length == 0) p.author = p.maintainer;
    if (p.maintainer.length == 0) p.maintainer = p.author;
    p.section = CYSafeString(fields[@"Section"]);
    NSString *desc = CYSafeString(fields[@"Description"]);
    NSRange nl = [desc rangeOfString:@"\n"];
    p.shortDescription = nl.location == NSNotFound ? desc : [desc substringToIndex:nl.location];
    p.longDescription = desc.length ? desc : p.shortDescription;
    p.depends = [CYSafeString(fields[@"Depends"]) stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    p.conflicts = [CYSafeString(fields[@"Conflicts"]) stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    p.replaces = [CYSafeString(fields[@"Replaces"]) stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    p.provides = [CYSafeString(fields[@"Provides"]) stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    p.filename = CYSafeString(fields[@"Filename"]);
    p.sha256 = CYSafeString(fields[@"SHA256"]).lowercaseString;
    p.sha1 = CYSafeString(fields[@"SHA1"]).lowercaseString;
    p.md5 = CYSafeString(fields[@"MD5sum"]).lowercaseString;
    p.size = strtoull(CYSafeString(fields[@"Size"]).UTF8String, NULL, 10);
    p.installedSize = strtoull(CYSafeString(fields[@"Installed-Size"]).UTF8String, NULL, 10);

    p.repoURLString = CYSafeString(sourceURL);
    NSString *repoName = CYSafeString(sourceName);
    if (repoName.length == 0) {
        NSString *host = [NSURL URLWithString:p.repoURLString].host;
        repoName = host.length ? host : @"Repository";
    }
    p.repoName = repoName;
    p.downloadURLString = CYResolveRepoReference(sourceURL, p.filename);

    NSString *icon = CYSafeString(fields[@"Icon"]);
    if (icon.length == 0) icon = CYSafeString(fields[@"Icon-URL"]);
    p.iconURLString = CYResolveRepoReference(sourceURL, icon);
    NSString *depiction = CYSafeString(fields[@"Depiction"]);
    p.depictionURLString = ([depiction.lowercaseString hasPrefix:@"http://"] || [depiction.lowercaseString hasPrefix:@"https://"]) ? depiction : @"";
    NSString *sileoDepiction = CYSafeString(fields[@"SileoDepiction"]);
    p.sileoDepictionURLString = ([sileoDepiction.lowercaseString hasPrefix:@"http://"] || [sileoDepiction.lowercaseString hasPrefix:@"https://"]) ? sileoDepiction : @"";
    NSString *homepage = CYSafeString(fields[@"Homepage"]);
    p.homepageURLString = ([homepage.lowercaseString hasPrefix:@"http://"] || [homepage.lowercaseString hasPrefix:@"https://"]) ? homepage : @"";
    return p;
}

+ (NSString *)formatByteSize:(unsigned long long)bytes
{
    return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
}

@end

@implementation CYSileoSource

- (instancetype)init
{
    if ((self = [super init])) {
        _urlString = @"";
        _name = @"";
        _sourceDescription = @"";
        _version = @"";
        _architectures = @"";
        _indexFileName = @"";
        _packages = @[];
    }
    return self;
}

+ (instancetype)sourceWithURLString:(NSString *)urlString
{
    CYSileoSource *s = [[CYSileoSource alloc] init];
    s.urlString = urlString;
    NSURL *url = [NSURL URLWithString:urlString];
    s.name = url.host.length ? url.host : @"Source";
    return s;
}

+ (instancetype)sourceFromMetadataDictionary:(NSDictionary *)dict
{
    CYSileoSource *s = [[CYSileoSource alloc] init];
    if (![dict isKindOfClass:NSDictionary.class]) return s;
    s.urlString = CYSafeString(dict[@"urlString"]);
    s.name = CYSafeString(dict[@"name"]);
    s.sourceDescription = CYSafeString(dict[@"sourceDescription"]);
    s.version = CYSafeString(dict[@"version"]);
    s.architectures = CYSafeString(dict[@"architectures"]);
    s.indexFileName = CYSafeString(dict[@"indexFileName"]);
    s.lastRefreshed = [dict[@"lastRefreshed"] isKindOfClass:NSNumber.class] ? [dict[@"lastRefreshed"] doubleValue] : 0;
    s.lastError = [dict[@"lastError"] isKindOfClass:NSString.class] ? dict[@"lastError"] : nil;
    s.cachedPackageCount = [dict[@"cachedPackageCount"] isKindOfClass:NSNumber.class] ? [dict[@"cachedPackageCount"] unsignedIntegerValue] : 0;
    s.packages = @[];
    if (s.name.length == 0) s.name = [NSURL URLWithString:s.urlString].host ?: @"Source";
    return s;
}

- (NSDictionary<NSString *, id> *)metadataDictionary
{
    return @{
        @"urlString": self.urlString ?: @"",
        @"name": self.name ?: @"",
        @"sourceDescription": self.sourceDescription ?: @"",
        @"version": self.version ?: @"",
        @"architectures": self.architectures ?: @"",
        @"indexFileName": self.indexFileName ?: @"",
        @"lastRefreshed": @(self.lastRefreshed),
        @"lastError": self.lastError ?: @"",
        @"cachedPackageCount": @(self.cachedPackageCount),
    };
}

- (NSString *)displayName
{
    if (self.name.length) return self.name;
    NSString *host = [NSURL URLWithString:self.urlString].host;
    return host.length ? host : (self.urlString.length ? self.urlString : @"Source");
}

@end
