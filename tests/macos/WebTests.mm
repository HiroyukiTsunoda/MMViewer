#import "Web.h"
#include <iostream>
#include <cstdlib>

static void Check(BOOL ok, const char *name) { if (!ok) { std::cerr << "FAIL: " << name << '\n'; std::exit(1); } std::cout << "PASS: " << name << '\n'; }
static BOOL Wait(BOOL (^condition)(void), double seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!condition() && deadline.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    return condition();
}
static id Evaluate(WKWebView *view, NSString *script) {
    __block BOOL done = NO; __block id value;
    [view evaluateJavaScript:script completionHandler:^(id result, NSError *error) { value = result; done = YES; if (error) std::cerr << error.localizedDescription.UTF8String << '\n'; }];
    Check(Wait(^BOOL { return done; }, 10), "JavaScript completion"); return value;
}
int main() {
    @autoreleasepool {
        [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"MMViewer-Web-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        [[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
        NSData *png = [[NSData alloc] initWithBase64EncodedString:@"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=" options:0];
        [png writeToFile:[root stringByAppendingPathComponent:@"image.png"] atomically:YES];
        NSString *markdown = @"# 日本語の見出し\n\n検索できる本文\n\n![local](image.png)\n![remote](https://example.invalid/tracker.png)\n\n[別文書](next.md#section)\n\n<script>window.pwned=1</script>\n\n```mermaid\nflowchart LR\nA[Markdownを読む] --> B[タブと読書位置を保存]\n```\n\n```mermaid\nsequenceDiagram\nAlice->>Bob: 日本語\n```\n\n```mermaid\n---\nconfig:\n  layout: elk\n---\nflowchart LR\nA-->B\n```\n\n```mermaid\nlowchart LR\nA-->B\n```\n";
        MMDocument *document = [MMDocument new]; document.source = markdown; document.html = MMHTML(markdown);
        MMWeb *web = [[MMWeb alloc] initWithResources:NSBundle.mainBundle.resourcePath];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,800) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO]; window.contentView = web.view; [window orderFront:nil];
        NSString *path = [root stringByAppendingPathComponent:@"test.md"];
        [web display:document path:path source:NO dark:NO wide:NO scroll:0 fragment:@""];
        __block BOOL ready = NO; NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:80];
        while (!ready && deadline.timeIntervalSinceNow > 0) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
            ready = [Evaluate(web.view, @"document.documentElement.dataset.ready === 'true'") boolValue];
        }
        Check(ready, "document and diagrams complete");
        NSDictionary *state = Evaluate(web.view, @"({diagrams:document.querySelectorAll('[data-rendered]').length, errors:document.querySelectorAll('[data-error]').length, image:document.querySelector('img')?.naturalWidth, pwned:!!window.pwned, heading:!!document.getElementById('日本語の見出し'), text:document.body.innerText})");
        Check([Evaluate(web.view, @"[...document.querySelectorAll('svg foreignObject')].every(el => !el.querySelector('p') || el.querySelector('p').getBoundingClientRect().width <= el.getBoundingClientRect().width + 1)") boolValue], "Japanese and Latin labels fit their measured width");
        Check([Evaluate(web.view, @"new Set([...document.querySelectorAll('svg [id],svg[id]')].map(el=>el.id)).size === document.querySelectorAll('svg [id],svg[id]').length") boolValue], "diagram IDs do not collide");
        Check([state[@"diagrams"] intValue] == 3, "official flowchart, sequence and ELK render");
        Check([state[@"errors"] intValue] == 1, "invalid Mermaid degrades independently");
        Check([state[@"image"] intValue] == 1, "local image rendered");
        Check(![state[@"pwned"] boolValue] && [state[@"heading"] boolValue], "HTML is inert; Japanese anchor exists");
        Check([state[@"text"] containsString:@"[画像: remote]"], "remote image blocked");
        __block NSString *link;
        web.onLink = ^(NSString *target) { link = target; };
        Evaluate(web.view, @"document.querySelector('a').click(); true");
        Check(Wait(^BOOL { return link != nil; }, 2) && [link isEqual:@"next.md#section"], "local link forwarded");
        __block BOOL found = NO; __block BOOL findDone = NO;
        [web.view findString:@"検索できる本文" withConfiguration:[WKFindConfiguration new] completionHandler:^(WKFindResult *result) { found = result.matchFound; findDone = YES; }];
        Check(Wait(^BOOL { return findDone; }, 3) && found, "native text search");
        [web display:document path:path source:YES dark:YES wide:YES scroll:0 fragment:@""];
        Check(Wait(^BOOL { return !web.view.loading; }, 10), "source navigation");
        Check([Evaluate(web.view, @"document.documentElement.classList.contains('dark') && !!document.querySelector('pre.source') && !document.querySelector('.diagram') && document.body.innerText.includes('flowchart LR')") boolValue], "dark source mode preserves Markdown");
        [window orderOut:nil]; [[NSFileManager defaultManager] removeItemAtPath:root error:nil];
        std::cout << "WebKit integration checks passed\n";
    } return 0;
}
