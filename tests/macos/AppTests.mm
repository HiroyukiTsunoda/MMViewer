#define MMVIEWER_TEST
#import "../../src/macos/App.mm"
#include <iostream>
#include <cstdlib>

static void Check(BOOL ok, const char *name) { if (!ok) { std::cerr << "FAIL: " << name << '\n'; std::exit(1); } std::cout << "PASS: " << name << '\n'; }
static BOOL Wait(BOOL (^condition)(void), double seconds = 10) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!condition() && deadline.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    return condition();
}
static void Write(NSString *path, NSString *text) { Check([text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil], "write test document"); }
static NSMenu *ContextMenu(MMApp *app, NSString *path) {
    NSInteger row = -1;
    for (NSInteger index = 0; index < app.outline.numberOfRows; ++index) {
        MMNode *node = [app.outline itemAtRow:index];
        if ([node.path isEqual:path]) { row = index; break; }
    }
    Check(row >= 0, "context target is visible");
    NSRect rect = [app.outline rectOfRow:row];
    NSPoint point = [app.outline convertPoint:NSMakePoint(NSMidX(rect), NSMidY(rect)) toView:nil];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:point modifierFlags:0 timestamp:0 windowNumber:app.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    NSMenu *menu = [app.outline menuForEvent:event]; [menu update]; return menu;
}
static NSString *CopiedPath(NSMenuItem *item) {
    // 利用者のクリップボードを退避し、コピー結果を読んだ直後に復元する。
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    NSMutableArray<NSPasteboardItem *> *saved = [NSMutableArray new];
    for (NSPasteboardItem *original in pasteboard.pasteboardItems) {
        NSPasteboardItem *copy = [NSPasteboardItem new];
        for (NSPasteboardType type in original.types) { NSData *data = [original dataForType:type]; if (data) [copy setData:data forType:type]; }
        [saved addObject:copy];
    }
    [NSApp sendAction:item.action to:item.target from:item];
    NSString *result = [pasteboard stringForType:NSPasteboardTypeString];
    [pasteboard clearContents]; if (saved.count) [pasteboard writeObjects:saved];
    return result;
}
int main() {
    @autoreleasepool {
        [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSString *name = [@"MMViewer-App-" stringByAppendingString:NSUUID.UUID.UUIDString];
        NSString *root = MMNormalize([NSTemporaryDirectory() stringByAppendingPathComponent:name]);
        [[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *a = [root stringByAppendingPathComponent:@"一つ目 資料.md"], *b = [root stringByAppendingPathComponent:@"二つ目.md"];
        Write(a, @"# 最初の本文"); Write(b, @"# 別の本文");
        MMApp *app = [MMApp new]; app.defaults = [[NSUserDefaults alloc] initWithSuiteName:name];
        [app buildMenu]; [app buildWindow]; [app.window orderFront:nil]; [app newTab:nil];
        NSMenuItem *currentCopy = [[NSApp.mainMenu itemWithTitle:@"ファイル"].submenu itemWithTitle:@"ファイルパスをコピー"];
        Check(currentCopy && ![app validateMenuItem:currentCopy], "empty tab disables path copy");
        Check(fabs(app.sidebar.frame.size.width - 250) < 2, "initial sidebar width");
        [app openPaths:@[a, b]];
        Check(Wait(^BOOL { return [app.visibleDocument.source isEqual:@"# 別の本文"]; }), "asynchronous file opening");
        Check(app.tabs.count == 2 && app.roots.count == 1, "tabs and parent registration");
        [app openPaths:@[a]];
        Check(Wait(^BOOL { return [app.visibleDocument.source isEqual:@"# 最初の本文"]; }), "tab switch reads correct document");
        Check(app.tabs.count == 2, "duplicate path does not create tab");
        Check(Wait(^BOOL { return !app.scanning && app.trees[root].children.count == 2; }), "context menu tree is ready");
        NSMenu *fileMenu = ContextMenu(app, b);
        NSMenuItem *fileCopy = [fileMenu itemWithTitle:@"ファイルパスをコピー"];
        Check([fileMenu itemWithTitle:@"開く"].enabled && [fileMenu itemWithTitle:@"Finderで表示"].enabled && fileCopy.enabled, "file context actions are enabled");
        Check(![fileMenu itemWithTitle:@"展開"].enabled && ![fileMenu itemWithTitle:@"リストから削除"].enabled, "file cannot use folder-only actions");
        Check([CopiedPath(fileCopy) isEqual:b] && [app.current.path isEqual:a], "copy uses right-clicked file without changing current tab");
        Check([app validateMenuItem:currentCopy] && [CopiedPath(currentCopy) isEqual:a], "file menu copies current document with Japanese and spaces");
        NSMenuItem *openItem = [fileMenu itemWithTitle:@"開く"];
        [NSApp sendAction:openItem.action to:openItem.target from:openItem];
        Check(Wait(^BOOL { return [app.current.path isEqual:b] && [app.visibleDocument.source isEqual:@"# 別の本文"]; }) && app.tabs.count == 2, "context open selects clicked file without duplicate tab");
        [app openPaths:@[a]];
        Check(Wait(^BOOL { return [app.visibleDocument.source isEqual:@"# 最初の本文"]; }), "restore original tab after context open");
        NSString *inserted = [root stringByAppendingPathComponent:@"0.md"];
        Write(inserted, @"# 一覧更新"); [app refreshTrees];
        Check(Wait(^BOOL { return !app.scanning && app.trees[root].children.count == 3; }), "tree changes while context menu is retained");
        Check([CopiedPath(fileCopy) isEqual:b], "context copy retains target after row positions change");
        [[NSFileManager defaultManager] removeItemAtPath:inserted error:nil]; [app refreshTrees];
        Check(Wait(^BOOL { return !app.scanning && app.trees[root].children.count == 2; }), "restore context test tree");
        NSMenu *folderMenu = ContextMenu(app, root);
        Check([folderMenu itemWithTitle:@"展開"].enabled && [folderMenu itemWithTitle:@"リストから削除"].enabled && [folderMenu itemWithTitle:@"Finderで表示"].enabled, "folder context actions remain enabled");
        Check(![folderMenu itemWithTitle:@"開く"].enabled && ![folderMenu itemWithTitle:@"登録フォルダを上へ"].enabled && ![folderMenu itemWithTitle:@"登録フォルダを下へ"].enabled, "folder actions respect type and ordering boundaries");
        Check([CopiedPath([folderMenu itemWithTitle:@"ファイルパスをコピー"]) isEqual:root], "context copy supports folder paths");
        NSMenuItem *collapse = [folderMenu itemWithTitle:@"折りたたむ"];
        [NSApp sendAction:collapse.action to:collapse.target from:collapse];
        Check(app.outline.numberOfRows == 1, "context collapses clicked folder");
        NSMenuItem *expand = [folderMenu itemWithTitle:@"展開"];
        [NSApp sendAction:expand.action to:expand.target from:expand];
        Check(app.outline.numberOfRows == 3, "context expands clicked folder");
        NSPoint blank = [app.outline convertPoint:NSMakePoint(20, NSMaxY([app.outline rectOfRow:app.outline.numberOfRows - 1]) + 20) toView:nil];
        NSEvent *blankEvent = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:blank modifierFlags:0 timestamp:0 windowNumber:app.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
        Check([app.outline menuForEvent:blankEvent] == nil, "blank area cannot act on previously selected file");
        [app setZoom:1.5]; [app toggleSource:nil]; app.current.scroll = 0.4; [app save];
        MMApp *restored = [MMApp new]; restored.defaults = app.defaults; [restored restore];
        Check(restored.tabs.count == 2 && restored.current.source && restored.current.zoom == 1.5 && restored.current.scroll == 0.4, "session preserves selection, source, zoom and position");
        [app toggleSource:nil];
        Write(a, @"# 自動更新した本文"); [app poll];
        Check(Wait(^BOOL { return [app.visibleDocument.source isEqual:@"# 自動更新した本文"]; }), "active document auto refresh");
        [app togglePause:nil]; Write(a, @"# 停止中の変更"); [app poll];
        Check(Wait(^BOOL { return !app.checking; }) && [app.visibleDocument.source isEqual:@"# 自動更新した本文"], "paused document remains unchanged");
        [app refresh:nil]; Check(Wait(^BOOL { return [app.visibleDocument.source isEqual:@"# 停止中の変更"]; }), "manual reload while paused");
        Check(app.current.paused, "manual reload preserves paused state");
        Check(Wait(^BOOL { return app.trees[root].children.count == 2; }), "folder scan applies document tree");
        [app.outline selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO]; [app removeFolder:nil];
        Check(app.roots.count == 0 && app.tabs.count == 2 && app.tabs[0].paused && app.tabs[1].paused, "remove root preserves tabs and pauses refresh");
        Check([[NSFileManager defaultManager] fileExistsAtPath:a], "remove root leaves actual file intact");
        [app openPaths:@[root]];
        Check(!app.tabs[0].paused && !app.tabs[1].paused && app.excluded.count == 0, "re-register resumes documents");
        NSInteger selected = app.selected; [app closeTab:nil]; Check(app.tabs.count == 1, "close tab");
        [app reopenTab:nil]; Check(app.tabs.count == 2 && [app.current.path isEqual:a], "reopen closed tab");
        (void)selected;
        Check(Wait(^BOOL { return !app.current.loading; }), "reopened tab loaded");
        [[NSFileManager defaultManager] removeItemAtPath:a error:nil]; [app poll];
        Check(Wait(^BOOL { return !app.checking; }) && [app.current.issue containsString:@"見つかりません"] && app.visibleDocument, "deletion preserves displayed document");
        [app stopEvents]; ++app.scanGeneration; [app.window orderOut:nil];
        NSString *lockPath = [root stringByAppendingPathComponent:@"instance.lock"];
        MMInstance *primary = [[MMInstance alloc] initWithPath:lockPath channel:name];
        MMInstance *secondary = [[MMInstance alloc] initWithPath:lockPath channel:name];
        Check(primary.primary && secondary.valid && !secondary.primary, "single-instance ownership");
        __block NSArray *received;
        [primary receive:^(NSArray *paths) { received = paths; }];
        Check([secondary forward:@[b] timeout:2] && [received isEqual:@[b]], "secondary process protocol acknowledged");
        MMInstance *unready = [[MMInstance alloc] initWithPath:lockPath channel:[name stringByAppendingString:@".unready"]];
        Check(![unready forward:@[b] timeout:.3] && !unready.primary, "timeout cannot create a second UI");
        [app.defaults removePersistentDomainForName:name];
        [[NSFileManager defaultManager] removeItemAtPath:root error:nil];
        std::cout << "App integration checks passed\n";
    } return 0;
}
