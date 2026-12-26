#import "Core.h"
#include "md4c-html.h"
#include <sys/stat.h>
#include <cstdlib>

@implementation MMNode
- (instancetype)init { if ((self = [super init])) { _path = @""; _name = @""; _children = @[]; _issue = @""; } return self; }
@end
@implementation MMDocument
@end

BOOL MMIsMarkdown(NSString *path) { return [@[@"md", @"markdown"] containsObject:path.pathExtension.lowercaseString]; }
NSString *MMNormalize(NSString *path) {
    if (!path.isAbsolutePath) path = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:path];
    NSString *candidate = path.stringByStandardizingPath;
    NSMutableArray<NSString *> *missing = [NSMutableArray new];
    while (candidate.length) {
        char *resolved = realpath(candidate.fileSystemRepresentation, nullptr);
        if (resolved) {
            NSString *result = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:resolved length:strlen(resolved)]; free(resolved);
            for (NSString *part in missing.reverseObjectEnumerator) result = [result stringByAppendingPathComponent:part];
            return result;
        }
        if ([candidate isEqual:@"/"]) break;
        [missing addObject:candidate.lastPathComponent]; candidate = candidate.stringByDeletingLastPathComponent;
    }
    return path.stringByStandardizingPath;
}
BOOL MMIsWithin(NSString *path, NSString *directory) {
    return [path isEqualToString:directory] || [path hasPrefix:[directory stringByAppendingString:[directory hasSuffix:@"/"] ? @"" : @"/"]];
}
NSString *MMEscape(NSString *text) {
    return [[[[text stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"] stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"] stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"] stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
}
NSString *MMJSON(id object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingFragmentsAllowed error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"null";
}
static MMNode *Scan(NSString *path, NSArray<NSString *> *excluded, MMCancellation cancel, NSUInteger depth) {
    MMNode *node = [MMNode new]; node.path = path; node.name = path.lastPathComponent.length ? path.lastPathComponent : path; node.directory = YES;
    if (cancel->load()) return node;
    for (NSString *removed in excluded) if (MMIsWithin(path, removed)) return node;
    if (depth > 128) { node.issue = @"階層が深すぎるため省略しました"; return node; }
    NSError *error;
    NSArray<NSURL *> *urls = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:[NSURL fileURLWithPath:path]
        includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey] options:0 error:&error];
    if (!urls) { node.issue = @"フォルダを確認できません"; return node; }
    NSMutableArray *children = [NSMutableArray new];
    for (NSURL *url in urls) {
        if (cancel->load()) return node;
        @autoreleasepool {
            BOOL skip = NO;
            for (NSString *removed in excluded) if (MMIsWithin(url.path, removed)) { skip = YES; break; }
            if (skip) continue;
            NSDictionary *values = [url resourceValuesForKeys:@[NSURLIsDirectoryKey, NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey] error:nil];
            if ([values[NSURLIsSymbolicLinkKey] boolValue]) continue;
            if ([values[NSURLIsDirectoryKey] boolValue]) {
                MMNode *child = Scan(url.path, excluded, cancel, depth + 1);
                if (child.children.count) [children addObject:child];
            } else if ([values[NSURLIsRegularFileKey] boolValue] && [url.pathExtension.lowercaseString isEqualToString:@"md"]) {
                MMNode *child = [MMNode new]; child.path = url.path; child.name = url.lastPathComponent; [children addObject:child];
            }
        }
    }
    [children sortUsingComparator:^NSComparisonResult(MMNode *a, MMNode *b) {
        if (a.directory != b.directory) return a.directory ? NSOrderedAscending : NSOrderedDescending;
        return [a.name localizedStandardCompare:b.name];
    }];
    node.children = children; return node;
}
MMNode *MMScanFolder(NSString *path, NSArray<NSString *> *excluded, MMCancellation cancel) { NSMutableArray *normalized = [NSMutableArray new];
    for (NSString *item in excluded) [normalized addObject:MMNormalize(item)];
    return Scan(MMNormalize(path), normalized, cancel, 0); }
static void AppendHTML(const MD_CHAR *bytes, MD_SIZE size, void *context) {
    [(__bridge NSMutableData *)context appendBytes:bytes length:size];
}
NSString *MMHTML(NSString *source) {
    NSData *bytes = [source dataUsingEncoding:NSUTF8StringEncoding]; NSMutableData *result = [NSMutableData new];
    int status = md_html((const char *)bytes.bytes, (MD_SIZE)bytes.length, AppendHTML, (__bridge void *)result,
        MD_DIALECT_GITHUB | MD_FLAG_NOHTML, MD_HTML_FLAG_SKIP_UTF8_BOM);
    return status == 0 ? [[NSString alloc] initWithData:result encoding:NSUTF8StringEncoding] : @"<p>Markdownを解析できません。</p>";
}
static void SetError(NSError **error, NSInteger code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"MMViewer" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
MMDocument *MMReadDocument(NSString *path, BOOL shiftJIS, NSError **error) {
    // 特殊ファイルを開かず、サイズ確認後も上限を超えて読み込まない。
    struct stat info{};
    if (stat(path.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode)) { SetError(error, 1, @"ファイルを読み込めません。移動・削除またはアクセス権を確認してください。"); return nil; }
    if (info.st_size > (off_t)MMMaximumDocumentBytes) { SetError(error, 2, @"10 MiBを超える文書は開けません。"); return nil; }
    NSInputStream *stream = [NSInputStream inputStreamWithFileAtPath:path]; [stream open];
    NSMutableData *data = [NSMutableData new]; uint8_t buffer[65536]; NSInteger count;
    while ((count = [stream read:buffer maxLength:sizeof(buffer)]) > 0) {
        [data appendBytes:buffer length:(NSUInteger)count];
        if (data.length > MMMaximumDocumentBytes) { [stream close]; SetError(error, 2, @"10 MiBを超える文書は開けません。"); return nil; }
    }
    [stream close]; if (count < 0) { SetError(error, 1, @"ファイルを読み込めません。"); return nil; }
    NSStringEncoding encoding = NSUTF8StringEncoding; NSString *label = @"UTF-8";
    const uint8_t *p = (const uint8_t *)data.bytes;
    if (data.length >= 2 && ((p[0] == 0xff && p[1] == 0xfe) || (p[0] == 0xfe && p[1] == 0xff))) { encoding = NSUTF16StringEncoding; label = @"UTF-16"; }
    else if (shiftJIS) { encoding = CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingDOSJapanese); label = @"CP932"; }
    NSString *source = [[NSString alloc] initWithData:data encoding:encoding];
    if (!source) { SetError(error, 3, @"UTF-8として読み込めません。CP932で開き直せます。"); return nil; }
    if ([source hasPrefix:@"\uFEFF"]) source = [source substringFromIndex:1];
    MMDocument *doc = [MMDocument new]; doc.source = source; doc.encoding = label; doc.html = MMHTML(source); return doc;
}
NSString *MMFingerprint(NSString *path) {
    struct stat st{}; if (stat(path.fileSystemRepresentation, &st) != 0) return @"missing";
    return [NSString stringWithFormat:@"%llu:%lld:%ld:%lld:%ld", (unsigned long long)st.st_ino, (long long)st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec, (long long)st.st_size, st.st_ctimespec.tv_nsec];
}
NSURL *MMResolveLink(NSString *target, NSString *documentPath) {
    NSURL *url = [NSURL URLWithString:target relativeToURL:[NSURL fileURLWithPath:documentPath]];
    if (!url) return nil;
    NSString *scheme = url.scheme.lowercaseString;
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) return url.absoluteURL;
    if ([scheme isEqualToString:@"file"] && (!url.host.length || [url.host isEqualToString:@"localhost"])) return url.absoluteURL;
    return nil;
}

BOOL MMTreesEqual(MMNode *a, MMNode *b) {
    if (!a || !b || ![a.path isEqual:b.path] || ![a.name isEqual:b.name] || ![a.issue isEqual:b.issue] || a.directory != b.directory || a.children.count != b.children.count) return NO;
    for (NSUInteger i = 0; i < a.children.count; ++i) if (!MMTreesEqual(a.children[i], b.children[i])) return NO;
    return YES;
}
