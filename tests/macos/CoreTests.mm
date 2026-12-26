#import "Core.h"
#include <cstdlib>
#include <iostream>
#include <unistd.h>

static int checks = 0;
static void Check(BOOL condition, const char *name) { ++checks; if (!condition) { std::cerr << "FAIL: " << name << '\n'; std::exit(1); } }
static void Write(NSString *path, NSData *data) {
    [[NSFileManager defaultManager] createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    Check([data writeToFile:path atomically:YES], "write fixture");
}
int main() {
    @autoreleasepool {
        NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"MMViewer-Core-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSString *path = [root stringByAppendingPathComponent:@"日本語/文書.MD"];
        NSString *text = @"# 見出し\n\n| A | B |\n| - | - |\n| 1 | 2 |\n\n- [x] 完了\n\n```mermaid\ngraph LR\nA-->B\n```\n<script>window.pwned=1</script>\n";
        Write(path, [text dataUsingEncoding:NSUTF8StringEncoding]); NSError *error;
        MMDocument *doc = MMReadDocument(path, NO, &error);
        Check(doc && [doc.source isEqual:text], "UTF-8 Japanese");
        Check([doc.html containsString:@"<table>"] && [doc.html containsString:@"type=\"checkbox\""], "GFM table and task list");
        Check([doc.html containsString:@"language-mermaid"], "Mermaid fenced code");
        Check(![doc.html containsString:@"<script>"] && [doc.html containsString:@"&lt;script&gt;"], "raw HTML is escaped");
        NSString *utf16 = [root stringByAppendingPathComponent:@"utf16.md"]; Write(utf16, [@"日本語 UTF-16" dataUsingEncoding:NSUTF16StringEncoding]);
        Check([MMReadDocument(utf16, NO, nil).source isEqual:@"日本語 UTF-16"], "UTF-16 BOM");
        NSString *bom = [root stringByAppendingPathComponent:@"bom.md"]; Write(bom, [@"\uFEFF先頭" dataUsingEncoding:NSUTF8StringEncoding]);
        Check([MMReadDocument(bom, NO, nil).source isEqual:@"先頭"], "UTF-8 BOM");
        NSString *cp932 = [root stringByAppendingPathComponent:@"sjis.md"];
        Write(cp932, [@"日本語" dataUsingEncoding:CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingDOSJapanese)]);
        Check(!MMReadDocument(cp932, NO, &error) && error.code == 3, "encoding selection required");
        Check([MMReadDocument(cp932, YES, nil).source isEqual:@"日本語"], "explicit CP932");
        Write([root stringByAppendingPathComponent:@"empty/note.txt"], [@"text" dataUsingEncoding:NSUTF8StringEncoding]);
        [[NSFileManager defaultManager] createSymbolicLinkAtPath:[root stringByAppendingPathComponent:@"日本語/loop"] withDestinationPath:root error:nil];
        auto cancel = std::make_shared<std::atomic_bool>(false);
        MMNode *tree = MMScanFolder(root, @[], cancel);
        Check(tree.children.count == 4 && tree.children[0].directory, "tree prunes empty folders and skips symlink loop");
        Check(tree.children[0].children.count == 1 && [tree.children[0].children[0].name isEqual:@"文書.MD"], "uppercase .MD in hierarchy");
        MMNode *filtered = MMScanFolder(root, @[[root stringByAppendingPathComponent:@"日本語"]], cancel);
        Check(filtered.children.count == 3, "excluded subtree");
        cancel->store(true); Check(MMScanFolder(root, @[], cancel).children.count == 0, "cancel scan");
        Check(MMIsWithin(@"/a/b/c", @"/a/b") && !MMIsWithin(@"/a/bc", @"/a/b"), "path boundary");
        Check([MMNormalize(MMResolveLink(@"../utf16.md#見出し", path).path) isEqual:MMNormalize(utf16)], "relative link with fragment");
        Check([MMResolveLink(@"https://example.com", path).scheme isEqual:@"https"], "external HTTPS link");
        Check(!MMResolveLink(@"javascript:alert(1)", path) && !MMResolveLink(@"file://server/secret.md", path), "unsafe schemes and network file URLs");
        Check(MMIsMarkdown(@"file.MARKDOWN") && !MMIsMarkdown(@"file.md.exe"), "document extension");
        NSString *before = MMFingerprint(path); Write(path, [@"updated longer text" dataUsingEncoding:NSUTF8StringEncoding]);
        Check(![before isEqual:MMFingerprint(path)], "file changes detected");
        NSString *large = [root stringByAppendingPathComponent:@"large.md"]; Write(large, [NSData data]);
        truncate(large.fileSystemRepresentation, MMMaximumDocumentBytes + 1);
        Check(!MMReadDocument(large, NO, &error) && error.code == 2, "oversize rejected");
        Check(!MMReadDocument(root, NO, &error), "directories rejected");
        Check(!MMReadDocument([root stringByAppendingPathComponent:@"missing.md"], NO, &error), "missing file");
        Check([MMEscape(@"<>&\"") isEqual:@"&lt;&gt;&amp;&quot;"], "HTML escaping");
        [[NSFileManager defaultManager] removeItemAtPath:root error:nil];
        std::cout << checks << " core checks passed\n";
    } return 0;
}
