#import <Cocoa/Cocoa.h>
#import <CoreServices/CoreServices.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <cmath>
#import "Core.h"
#import "Web.h"
#import "Instance.h"
#include <unistd.h>
#include <algorithm>

@interface MMTab : NSObject
@property(copy) NSString *identifier;
@property(copy) NSString *path;
@property(copy) NSString *stamp;
@property(copy) NSString *issue;
@property(copy) NSString *fragment;
@property double zoom;
@property double scroll;
@property BOOL source;
@property BOOL paused;
@property BOOL shiftJIS;
@property NSUInteger generation;
@property BOOL loading;
@end
@implementation MMTab
- (instancetype)init {
    if ((self = [super init])) { _identifier = NSUUID.UUID.UUIDString; _path = @""; _stamp = @""; _issue = @""; _fragment = @""; _zoom = 1; } return self;
}
@end

@interface MMDropView : NSView
@property(copy) void (^openPaths)(NSArray<NSString *> *paths);
@end
@implementation MMDropView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender { return NSDragOperationCopy; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSArray<NSURL *> *urls = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    if (urls.count && _openPaths) { _openPaths([urls valueForKey:@"path"]); return YES; } return NO;
}
@end

@interface MMOutlineView : NSOutlineView
@end
@implementation MMOutlineView
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSInteger row = [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    MMNode *node = [self itemAtRow:row];
    if (!node) return nil;
    // メニュー表示中に一覧が更新されても、右クリックした対象を保持する。
    NSMenu *menu = [self.menu copy];
    for (NSMenuItem *item in menu.itemArray) if (!item.separatorItem) item.representedObject = node;
    return menu;
}
@end

@interface MMApp : NSObject <NSApplicationDelegate, NSWindowDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSplitViewDelegate, NSSearchFieldDelegate, NSMenuItemValidation>
@property(strong) NSWindow *window;
@property(strong) NSSplitView *split;
@property(strong) NSScrollView *sidebar;
@property(strong) NSOutlineView *outline;
@property(strong) NSScrollView *tabScroll;
@property(strong) NSStackView *tabStack;
@property(strong) NSStackView *searchBar;
@property(strong) NSSearchField *search;
@property(strong) NSTextField *status;
@property(strong) NSTextField *zoomLabel;
@property(strong) MMWeb *web;
@property(strong) NSMutableArray<MMTab *> *tabs;
@property(strong) NSMutableArray<MMTab *> *closedTabs;
@property(strong) NSMutableArray<NSString *> *roots;
@property(strong) NSMutableArray<NSString *> *excluded;
@property(strong) NSMutableDictionary<NSString *, MMNode *> *trees;
@property(strong) NSMutableSet<NSString *> *expanded;
@property(strong) NSCache<NSString *, MMDocument *> *cache;
@property(strong) MMDocument *visibleDocument;
@property(strong) NSUserDefaults *defaults;
@property(strong) NSTimer *timer;
@property(strong) NSMutableArray<NSString *> *pendingPaths;
@property NSInteger selected;
@property BOOL dark;
@property BOOL wide;
@property BOOL checking;
@property BOOL starting;
@property BOOL building;
@property BOOL scanning;
@property BOOL applyingTree;
@property NSUInteger scanGeneration;
@property NSUInteger eventGeneration;
@property NSUInteger ticks;
@property double sidebarWidth;
@property BOOL sidebarHidden;
- (void)openPaths:(NSArray<NSString *> *)paths;
- (void)refreshTrees;
@end

static NSButton *Button(NSString *title, id target, SEL action) {
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action]; button.bezelStyle = NSBezelStyleRounded; [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal]; return button;
}
static NSTextField *Label(NSString *text) { NSTextField *label = [NSTextField labelWithString:text]; label.lineBreakMode = NSLineBreakByTruncatingMiddle; return label; }
static void Events(ConstFSEventStreamRef stream, void *context, size_t count, void *paths, const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]);

@implementation MMApp {
    MMCancellation _scanCancel;
    FSEventStreamRef _events;
}
- (instancetype)init {
    if ((self = [super init])) {
        _tabs = [NSMutableArray new]; _closedTabs = [NSMutableArray new]; _roots = [NSMutableArray new]; _excluded = [NSMutableArray new];
        _trees = [NSMutableDictionary new]; _expanded = [NSMutableSet new]; _pendingPaths = [NSMutableArray new];
        _cache = [NSCache new]; _cache.countLimit = 8; _cache.totalCostLimit = 32 * 1024 * 1024;
        _defaults = NSUserDefaults.standardUserDefaults; _sidebarWidth = 250;
    } return self;
}
- (MMTab *)current { return _selected >= 0 && _selected < (NSInteger)_tabs.count ? _tabs[_selected] : nil; }
- (void)applicationWillFinishLaunching:(NSNotification *)notification { [self buildMenu]; }
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self restore]; [self buildWindow];
    NSArray *arguments = NSProcessInfo.processInfo.arguments;
    for (NSUInteger i = 1; i < arguments.count; ++i) if (![arguments[i] hasPrefix:@"-"]) [_pendingPaths addObject:arguments[i]];
    if (!_tabs.count) [_tabs addObject:[MMTab new]];
    _selected = std::clamp<NSInteger>(_selected, 0, _tabs.count - 1);
    _starting = YES; [self selectTab:_selected]; _starting = NO; [self openPaths:_pendingPaths]; [_pendingPaths removeAllObjects];
    [self refreshTrees]; [self restartEvents];
    __weak MMApp *weak = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *timer) { [weak poll]; }];
    [_window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
}
- (void)application:(NSApplication *)sender openFiles:(NSArray<NSString *> *)filenames {
    if (_window) { [self openPaths:filenames]; [_window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
    else [_pendingPaths addObjectsFromArray:filenames];
    [sender replyToOpenOrPrint:NSApplicationDelegateReplySuccess];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible { [_window makeKeyAndOrderFront:nil]; return YES; }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
- (void)applicationWillTerminate:(NSNotification *)notification {
    [self save]; if (_scanCancel) _scanCancel->store(true); [_timer invalidate]; [self stopEvents];
}
- (NSMenuItem *)item:(NSString *)title action:(SEL)action key:(NSString *)key menu:(NSMenu *)menu modifiers:(NSEventModifierFlags)modifiers {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key]; item.target = self; item.keyEquivalentModifierMask = modifiers; [menu addItem:item]; return item;
}
- (void)buildMenu {
    NSMenu *main = [NSMenu new]; NSApp.mainMenu = main;
    NSMenu *(^submenu)(NSString *) = ^NSMenu *(NSString *title) { NSMenuItem *parent = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""]; NSMenu *menu = [[NSMenu alloc] initWithTitle:title]; parent.submenu = menu; [main addItem:parent]; return menu; };
    auto cmd = NSEventModifierFlagCommand; auto shift = cmd | NSEventModifierFlagShift;
    NSMenu *app = submenu(@"MMViewer"); [self item:@"MMViewerについて" action:@selector(about:) key:@"" menu:app modifiers:0];
    [app addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit = [self item:@"MMViewerを終了" action:@selector(terminate:) key:@"q" menu:app modifiers:cmd]; quit.target = NSApp;
    NSMenu *file = submenu(@"ファイル");
    [self item:@"ファイルを開く…" action:@selector(openFile:) key:@"o" menu:file modifiers:cmd];
    [self item:@"フォルダを開く…" action:@selector(openFolder:) key:@"o" menu:file modifiers:shift];
    [file addItem:NSMenuItem.separatorItem];
    [self item:@"新しいタブ" action:@selector(newTab:) key:@"t" menu:file modifiers:cmd];
    [self item:@"タブを閉じる" action:@selector(closeTab:) key:@"w" menu:file modifiers:cmd];
    [self item:@"閉じたタブを復元" action:@selector(reopenTab:) key:@"t" menu:file modifiers:shift];
    [self item:@"Finderで表示" action:@selector(reveal:) key:@"" menu:file modifiers:0];
    [self item:@"ファイルパスをコピー" action:@selector(copyFilePath:) key:@"" menu:file modifiers:0];
    [self item:@"CP932で開き直す" action:@selector(openShiftJIS:) key:@"" menu:file modifiers:0];
    NSMenu *edit = submenu(@"編集");
    for (NSArray *row in @[@[@"コピー",@"copy:",@"c"], @[@"すべて選択",@"selectAll:",@"a"], @[@"貼り付け",@"paste:",@"v"], @[@"カット",@"cut:",@"x"]]) {
        NSMenuItem *item = [self item:row[0] action:NSSelectorFromString(row[1]) key:row[2] menu:edit modifiers:cmd]; item.target = nil;
    }
    [edit addItem:NSMenuItem.separatorItem];
    [self item:@"本文を検索" action:@selector(showSearch:) key:@"f" menu:edit modifiers:cmd];
    [self item:@"次を検索" action:@selector(findNext:) key:@"g" menu:edit modifiers:cmd];
    [self item:@"前を検索" action:@selector(findPrevious:) key:@"g" menu:edit modifiers:shift];
    NSMenu *view = submenu(@"表示");
    [self item:@"サイドバーを表示／非表示" action:@selector(toggleSidebar:) key:@"b" menu:view modifiers:cmd];
    [self item:@"ソース表示" action:@selector(toggleSource:) key:@"u" menu:view modifiers:cmd];
    [self item:@"全幅表示" action:@selector(toggleWide:) key:@"" menu:view modifiers:0];
    [self item:@"ダーク表示" action:@selector(toggleTheme:) key:@"d" menu:view modifiers:shift];
    [self item:@"再読み込み" action:@selector(refresh:) key:@"r" menu:view modifiers:cmd];
    [self item:@"自動更新を停止" action:@selector(togglePause:) key:@"" menu:view modifiers:0];
    [view addItem:NSMenuItem.separatorItem];
    [self item:@"拡大" action:@selector(zoomIn:) key:@"+" menu:view modifiers:cmd];
    [self item:@"拡大" action:@selector(zoomIn:) key:@"=" menu:view modifiers:cmd].hidden = YES;
    [self item:@"縮小" action:@selector(zoomOut:) key:@"-" menu:view modifiers:cmd];
    [self item:@"実際のサイズ" action:@selector(zoomReset:) key:@"0" menu:view modifiers:cmd];
    NSMenu *window = submenu(@"ウインドウ"); NSApp.windowsMenu = window;
    [self item:@"次のタブ" action:@selector(nextTab:) key:@"]" menu:window modifiers:shift];
    [self item:@"前のタブ" action:@selector(previousTab:) key:@"[" menu:window modifiers:shift];
    [self item:@"タブを左へ移動" action:@selector(moveTabLeft:) key:@"" menu:window modifiers:0];
    [self item:@"タブを右へ移動" action:@selector(moveTabRight:) key:@"" menu:window modifiers:0];
    NSMenuItem *minimize = [self item:@"しまう" action:@selector(performMiniaturize:) key:@"m" menu:window modifiers:cmd]; minimize.target = nil;
}
- (void)buildWindow {
    _building = YES;
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1140, 780) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"MMViewer"; _window.minSize = NSMakeSize(680, 440); _window.delegate = self; _window.releasedWhenClosed = NO;
    [_window center]; [_window setFrameAutosaveName:@"MMViewer.MainWindow"];
    _window.appearance = [NSAppearance appearanceNamed:_dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    MMDropView *root = [[MMDropView alloc] initWithFrame:_window.contentView.bounds]; _window.contentView = root;
    [root registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    __weak MMApp *weak = self; root.openPaths = ^(NSArray *paths) { [weak openPaths:paths]; };
    NSStackView *outer = [NSStackView stackViewWithViews:@[]]; outer.orientation = NSUserInterfaceLayoutOrientationVertical; outer.spacing = 0; outer.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:outer]; [NSLayoutConstraint activateConstraints:@[[outer.topAnchor constraintEqualToAnchor:root.topAnchor], [outer.bottomAnchor constraintEqualToAnchor:root.bottomAnchor], [outer.leadingAnchor constraintEqualToAnchor:root.leadingAnchor], [outer.trailingAnchor constraintEqualToAnchor:root.trailingAnchor]]];
    NSStackView *toolbar = [NSStackView stackViewWithViews:@[Button(@"サイドバー", self, @selector(toggleSidebar:)), Button(@"ファイルを開く", self, @selector(openFile:)), Button(@"フォルダを開く", self, @selector(openFolder:)), Button(@"再読み込み", self, @selector(refresh:)), Button(@"検索", self, @selector(showSearch:)), Button(@"ソース", self, @selector(toggleSource:)), Button(@"テーマ", self, @selector(toggleTheme:))]];
    NSView *toolbarSpace = [NSView new]; [toolbarSpace setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal]; [toolbar addArrangedSubview:toolbarSpace];
    toolbar.spacing = 8; toolbar.edgeInsets = NSEdgeInsetsMake(9, 12, 9, 12); toolbar.distribution = NSStackViewDistributionFill;
    [outer addArrangedSubview:toolbar]; [toolbar.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;
    _tabStack = [NSStackView stackViewWithViews:@[]]; _tabStack.spacing = 3; _tabStack.edgeInsets = NSEdgeInsetsMake(4, 8, 4, 8); _tabStack.translatesAutoresizingMaskIntoConstraints = NO;
    _tabScroll = [NSScrollView new]; _tabScroll.documentView = _tabStack; _tabScroll.hasHorizontalScroller = YES; _tabScroll.autohidesScrollers = YES; _tabScroll.drawsBackground = NO;
    [_tabStack.heightAnchor constraintEqualToAnchor:_tabScroll.contentView.heightAnchor].active = YES;
    [outer addArrangedSubview:_tabScroll]; [_tabScroll.heightAnchor constraintEqualToConstant:42].active = YES; [_tabScroll.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;
    _search = [NSSearchField new]; _search.placeholderString = @"本文を検索"; _search.target = self; _search.action = @selector(findNext:); _search.delegate = self;
    _searchBar = [NSStackView stackViewWithViews:@[_search, Button(@"前へ", self, @selector(findPrevious:)), Button(@"次へ", self, @selector(findNext:)), Button(@"閉じる", self, @selector(hideSearch:))]];
    _searchBar.edgeInsets = NSEdgeInsetsMake(5, 14, 5, 14); _searchBar.spacing = 8; _searchBar.hidden = YES;
    [outer addArrangedSubview:_searchBar]; [_searchBar.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;
    _split = [NSSplitView new]; _split.vertical = YES; _split.dividerStyle = NSSplitViewDividerStyleThin; _split.delegate = self;
    _outline = [MMOutlineView new]; NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"]; column.title = @"フォルダ"; column.width = 245; [_outline addTableColumn:column]; _outline.outlineTableColumn = column; _outline.headerView = nil; _outline.rowHeight = 28; _outline.dataSource = self; _outline.delegate = self; _outline.target = self; _outline.action = @selector(treeClick:); _outline.indentationPerLevel = 14; _outline.style = NSTableViewStyleSourceList;
    NSMenu *context = [NSMenu new];
    [self item:@"開く" action:@selector(openTreeItem:) key:@"" menu:context modifiers:0];
    [self item:@"Finderで表示" action:@selector(revealTreeItem:) key:@"" menu:context modifiers:0];
    [self item:@"ファイルパスをコピー" action:@selector(copyTreePath:) key:@"" menu:context modifiers:0];
    [context addItem:NSMenuItem.separatorItem];
    [self item:@"展開" action:@selector(expandFolder:) key:@"" menu:context modifiers:0]; [self item:@"折りたたむ" action:@selector(collapseFolder:) key:@"" menu:context modifiers:0];
    [self item:@"リストから削除" action:@selector(removeFolder:) key:@"" menu:context modifiers:0];
    [self item:@"登録フォルダを上へ" action:@selector(moveRootUp:) key:@"" menu:context modifiers:0]; [self item:@"登録フォルダを下へ" action:@selector(moveRootDown:) key:@"" menu:context modifiers:0];
    _outline.menu = context;
    _sidebar = [NSScrollView new]; _sidebar.documentView = _outline; _sidebar.hasVerticalScroller = YES; _sidebar.hasHorizontalScroller = YES; _sidebar.autohidesScrollers = YES;
    _web = [[MMWeb alloc] initWithResources:NSBundle.mainBundle.resourcePath];
    _web.onFiles = ^(NSArray<NSString *> *paths) { [weak openPaths:paths]; };
    _web.onLink = ^(NSString *target) { [weak followLink:target]; };
    _web.onScroll = ^(double ratio) { MMTab *tab = [weak current]; if (std::isfinite(ratio)) tab.scroll = std::clamp(ratio, 0.0, 1.0); };
    _web.onStatus = ^(NSString *message) { if (message.length) weak.status.stringValue = message; };
    [_split addSubview:_sidebar]; [_split addSubview:_web.view];
    [outer addArrangedSubview:_split]; [_split.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;
    [_split setHoldingPriority:NSLayoutPriorityDefaultLow forSubviewAtIndex:1];
    _status = Label(@"ファイルまたはフォルダを開いてください"); _status.textColor = NSColor.secondaryLabelColor; _status.font = [NSFont systemFontOfSize:11];
    _zoomLabel = Label(@"100%"); _zoomLabel.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    NSView *footerSpace = [NSView new]; [footerSpace setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *footer = [NSStackView stackViewWithViews:@[_status, footerSpace, _zoomLabel]]; footer.spacing = 10; footer.edgeInsets = NSEdgeInsetsMake(5, 12, 5, 12); [_status setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [outer addArrangedSubview:footer]; [footer.widthAnchor constraintEqualToAnchor:outer.widthAnchor].active = YES;
    [root layoutSubtreeIfNeeded]; [_split setPosition:_sidebarWidth ofDividerAtIndex:0]; _sidebar.hidden = _sidebarHidden; [_split adjustSubviews]; _building = NO;
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskScrollWheel handler:^NSEvent *(NSEvent *event) {
        if (event.window != weak.window) return event;
        if (event.type == NSEventTypeScrollWheel && (event.modifierFlags & NSEventModifierFlagCommand)) {
            if (fabs(event.scrollingDeltaY) > 0.1) [weak setZoom:[weak current].zoom * (event.scrollingDeltaY > 0 ? 1.05 : 1 / 1.05)]; return nil;
        }
        if (event.type == NSEventTypeKeyDown) {
            if (event.keyCode == 53 && !weak.searchBar.hidden) { [weak hideSearch:nil]; return nil; }
            if (event.keyCode == 96) { [weak refresh:nil]; return nil; }
            if (event.keyCode == 48 && (event.modifierFlags & NSEventModifierFlagControl)) { if (event.modifierFlags & NSEventModifierFlagShift) [weak previousTab:nil]; else [weak nextTab:nil]; return nil; }
        }
        return event;
    }];
}
- (void)restore {
    NSDictionary *session = [_defaults dictionaryForKey:@"session"];
    if (![session isKindOfClass:NSDictionary.class]) return;
    for (NSString *key in @[@"roots", @"excluded", @"expanded"]) {
        id value = session[key]; if (![value isKindOfClass:NSArray.class]) continue;
        for (id path in value) if ([path isKindOfClass:NSString.class] && [path isAbsolutePath]) {
            if ([key isEqual:@"roots"]) { if (![_roots containsObject:path]) [_roots addObject:path]; }
            else if ([key isEqual:@"excluded"]) [_excluded addObject:path]; else [_expanded addObject:path];
        }
    }
    if ([session[@"tabs"] isKindOfClass:NSArray.class]) for (id row in session[@"tabs"]) {
        if (![row isKindOfClass:NSDictionary.class] || ![row[@"path"] isKindOfClass:NSString.class]) continue;
        MMTab *tab = [MMTab new]; tab.path = row[@"path"];
        if (tab.path.length && !tab.path.isAbsolutePath) continue;
        tab.zoom = std::clamp([row[@"zoom"] doubleValue], 0.5, 3.0); tab.scroll = std::clamp([row[@"scroll"] doubleValue], 0.0, 1.0);
        tab.source = [row[@"source"] boolValue]; tab.paused = [row[@"paused"] boolValue]; tab.shiftJIS = [row[@"shiftJIS"] boolValue]; [_tabs addObject:tab];
    }
    _selected = [session[@"selected"] integerValue]; _dark = [session[@"dark"] boolValue]; _wide = [session[@"wide"] boolValue]; _sidebarHidden = [session[@"sidebarHidden"] boolValue];
    _sidebarWidth = session[@"sidebarWidth"] ? std::clamp([session[@"sidebarWidth"] doubleValue], 160.0, 600.0) : 250;
}
- (void)save {
    NSMutableArray *tabs = [NSMutableArray new];
    for (MMTab *tab in _tabs) [tabs addObject:@{@"path":tab.path, @"zoom":@(tab.zoom), @"scroll":@(tab.scroll), @"source":@(tab.source), @"paused":@(tab.paused), @"shiftJIS":@(tab.shiftJIS)}];
    [_defaults setObject:@{@"tabs":tabs, @"roots":_roots, @"excluded":_excluded, @"expanded":_expanded.allObjects, @"selected":@(_selected), @"dark":@(_dark), @"wide":@(_wide), @"sidebarHidden":@(_sidebar.hidden), @"sidebarWidth":@(_sidebarWidth)} forKey:@"session"];
}
- (void)renderTabs {
    for (NSView *view in [_tabStack.arrangedSubviews copy]) { [_tabStack removeArrangedSubview:view]; [view removeFromSuperview]; }
    for (NSUInteger i = 0; i < _tabs.count; ++i) {
        MMTab *tab = _tabs[i]; NSString *name = tab.path.length ? tab.path.lastPathComponent : @"新しいタブ";
        NSButton *select = Button(name, self, @selector(tabClicked:)); select.tag = i; select.toolTip = tab.path; select.buttonType = NSButtonTypePushOnPushOff; select.state = i == (NSUInteger)_selected ? NSControlStateValueOn : NSControlStateValueOff;
        select.contentTintColor = i == (NSUInteger)_selected ? NSColor.controlAccentColor : NSColor.labelColor;
        [select.widthAnchor constraintLessThanOrEqualToConstant:210].active = YES;
        NSButton *close = Button(@"×", self, @selector(closeTab:)); close.tag = i; close.toolTip = @"タブを閉じる"; [close.widthAnchor constraintEqualToConstant:26].active = YES;
        NSStackView *group = [NSStackView stackViewWithViews:@[select, close]]; group.spacing = 0; [_tabStack addArrangedSubview:group];
    }
    [_tabStack addArrangedSubview:Button(@"＋", self, @selector(newTab:))];
    [_tabStack layoutSubtreeIfNeeded];
    if (_selected < (NSInteger)_tabs.count) [_tabStack scrollRectToVisible:_tabStack.arrangedSubviews[_selected].frame];
}
- (void)tabClicked:(NSButton *)sender { [self selectTab:sender.tag]; }
- (void)selectTab:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_tabs.count) return;
    _selected = index; _visibleDocument = nil; [self renderTabs];
    MMTab *tab = self.current; _window.title = tab.path.length ? [tab.path.lastPathComponent stringByAppendingString:@" — MMViewer"] : @"MMViewer";
    _window.representedFilename = tab.path; _web.view.pageZoom = tab.zoom; [self updateStatus];
    MMDocument *cached = [_cache objectForKey:tab.identifier];
    if (cached) { _visibleDocument = cached; [self display]; [self updateStatus]; }
    else {
        MMDocument *placeholder = [MMDocument new]; placeholder.source = @"";
        placeholder.html = _starting && tab.paused ? @"<p>このタブの自動更新は停止しています。タブを選び直すか、Command+Rで文書を読み込めます。</p>" : tab.path.length ? @"<p>文書を読み込んでいます…</p>" : @"<div class=\"empty\"><h1>MMViewer</h1><p>MarkdownとMermaidを、Macで。</p><p>ファイルやフォルダをここにドロップするか、<br>Command+Oでファイルを開いてください。</p></div>";
        [_web display:placeholder path:@"" source:NO dark:_dark wide:_wide scroll:0 fragment:@""];
    }
    if (tab.path.length && !(_starting && tab.paused)) [self loadTab:tab force:!cached]; [self save];
}
- (void)display {
    if (!_visibleDocument) return;
    MMTab *tab = self.current;
    [_web display:_visibleDocument path:tab.path source:tab.source dark:_dark wide:_wide scroll:tab.scroll fragment:tab.fragment]; tab.fragment = @"";
    _web.view.pageZoom = tab.zoom;
}
- (void)updateStatus {
    MMTab *tab = self.current;
    _status.stringValue = tab.issue.length ? tab.issue : (tab.path.length ? [NSString stringWithFormat:@"%@%@%@", tab.path, tab.paused ? @"  自動更新停止" : @"", _visibleDocument.encoding.length ? [@"  " stringByAppendingString:_visibleDocument.encoding] : @""] : @"閲覧専用  ·  Markdown / Mermaid");
    _status.toolTip = _status.stringValue; _zoomLabel.stringValue = [NSString stringWithFormat:@"%.0f%%", tab.zoom * 100];
}
- (void)loadTab:(MMTab *)tab force:(BOOL)force {
    tab.loading = YES; NSUInteger generation = ++tab.generation; NSString *path = tab.path, *oldStamp = tab.stamp; BOOL shiftJIS = tab.shiftJIS;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *stamp = MMFingerprint(path); NSError *error; MMDocument *doc;
        if (force || ![stamp isEqual:oldStamp]) doc = MMReadDocument(path, shiftJIS, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != tab.generation || ![self.tabs containsObject:tab]) return;
            tab.loading = NO;
            if (!doc && !error) return;
            tab.stamp = stamp;
            if (doc) {
                [self.cache setObject:doc forKey:tab.identifier cost:doc.source.length * 2 + doc.html.length * 2]; tab.issue = @"";
                if (self.current == tab) { self.visibleDocument = doc; [self display]; [self updateStatus]; }
            } else {
                tab.issue = error.localizedDescription;
                if (self.current == tab) {
                    if (!self.visibleDocument) {
                        MMDocument *message = [MMDocument new]; message.source = tab.issue; message.html = [NSString stringWithFormat:@"<h1>文書を開けません</h1><p>%@</p><p>文字コードがCP932の場合は、ファイルメニューから「CP932で開き直す」を選んでください。</p>", MMEscape(tab.issue)];
                        [self.web display:message path:path source:NO dark:self.dark wide:self.wide scroll:0 fragment:@""];
                    }
                    [self updateStatus];
                }
            }
        });
    });
}
- (void)openPaths:(NSArray<NSString *> *)paths {
    BOOL foldersChanged = NO;
    for (NSString *input in paths) {
        NSString *path = MMNormalize(input); BOOL directory = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&directory] && directory) {
            foldersChanged = YES;
            if (![_roots containsObject:path]) [_roots addObject:path]; [_expanded addObject:path];
            [_excluded filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *removed, NSDictionary *bindings) { return !MMIsWithin(removed, path) && !MMIsWithin(path, removed); }]];
            for (MMTab *tab in _tabs) if (MMIsWithin(tab.path, path)) tab.paused = NO;
        } else if (MMIsMarkdown(path)) {
            BOOL covered = NO;
            for (NSString *root in _roots) if (MMIsWithin(path, root)) { covered = YES; break; }
            for (NSString *removed in _excluded) if (MMIsWithin(path, removed)) { covered = YES; break; }
            for (NSString *root in _roots) if (MMIsWithin(path, root)) {
                NSString *parent = path.stringByDeletingLastPathComponent;
                while (MMIsWithin(parent, root)) { [_expanded addObject:parent]; if ([parent isEqual:root]) break; parent = parent.stringByDeletingLastPathComponent; }
            }
            if (!covered) { NSString *parent = path.stringByDeletingLastPathComponent; [_roots addObject:parent]; [_expanded addObject:parent]; foldersChanged = YES; }
            NSUInteger existing = [_tabs indexOfObjectPassingTest:^BOOL(MMTab *tab, NSUInteger index, BOOL *stop) { return [tab.path isEqual:path]; }];
            if (existing != NSNotFound) { [self selectTab:existing]; continue; }
            MMTab *tab = [MMTab new]; tab.path = path;
            if (_tabs.count == 1 && !self.current.path.length) [_tabs removeAllObjects];
            [_tabs addObject:tab]; [self selectTab:_tabs.count - 1];
        } else _status.stringValue = @".md、.markdown、またはフォルダを開いてください。";
    }
    if (foldersChanged) { [self refreshTrees]; [self restartEvents]; } [self save];
}
- (void)openFile:(id)sender { NSOpenPanel *panel = [NSOpenPanel openPanel]; panel.canChooseFiles = YES; panel.canChooseDirectories = NO; panel.allowsMultipleSelection = YES; panel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"md"], [UTType typeWithFilenameExtension:@"markdown"]]; [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse result) { if (result == NSModalResponseOK) [self openPaths:[panel.URLs valueForKey:@"path"]]; }]; }
- (void)openFolder:(id)sender { NSOpenPanel *panel = [NSOpenPanel openPanel]; panel.canChooseFiles = NO; panel.canChooseDirectories = YES; panel.allowsMultipleSelection = YES; [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse result) { if (result == NSModalResponseOK) [self openPaths:[panel.URLs valueForKey:@"path"]]; }]; }
- (void)newTab:(id)sender { [_tabs addObject:[MMTab new]]; [self selectTab:_tabs.count - 1]; }
- (void)closeTab:(id)sender {
    NSInteger index = [sender isKindOfClass:NSButton.class] ? [sender tag] : _selected; if (index < 0 || index >= (NSInteger)_tabs.count) return;
    MMTab *tab = _tabs[index]; ++tab.generation; if (tab.path.length) { [_closedTabs addObject:tab]; if (_closedTabs.count > 20) [_closedTabs removeObjectAtIndex:0]; }
    [_cache removeObjectForKey:tab.identifier]; [_tabs removeObjectAtIndex:index];
    if (!_tabs.count) [_tabs addObject:[MMTab new]];
    [self selectTab:std::clamp<NSInteger>(_selected - (index < _selected ? 1 : 0), 0, _tabs.count - 1)];
}
- (void)reopenTab:(id)sender { if (!_closedTabs.count) return; MMTab *tab = _closedTabs.lastObject; [_closedTabs removeLastObject]; [_tabs addObject:tab]; [self selectTab:_tabs.count - 1]; }
- (void)nextTab:(id)sender { [self selectTab:(_selected + 1) % _tabs.count]; }
- (void)previousTab:(id)sender { [self selectTab:(_selected + _tabs.count - 1) % _tabs.count]; }
- (void)moveTabLeft:(id)sender { if (_selected > 0) { [_tabs exchangeObjectAtIndex:_selected withObjectAtIndex:_selected - 1]; [self selectTab:_selected - 1]; } }
- (void)moveTabRight:(id)sender { if (_selected + 1 < (NSInteger)_tabs.count) { [_tabs exchangeObjectAtIndex:_selected withObjectAtIndex:_selected + 1]; [self selectTab:_selected + 1]; } }
- (void)reveal:(id)sender { if (self.current.path.length) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:self.current.path]]]; }
- (void)copyPath:(NSString *)path {
    if (!path.length) return;
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    _status.stringValue = [pasteboard setString:path forType:NSPasteboardTypeString] ? @"ファイルパスをコピーしました" : @"ファイルパスをコピーできませんでした";
}
- (void)copyFilePath:(id)sender { [self copyPath:self.current.path]; }
- (void)openShiftJIS:(id)sender { self.current.shiftJIS = YES; [self loadTab:self.current force:YES]; [self save]; }
- (void)refresh:(id)sender { [self refreshTrees]; if (self.current.path.length) [self loadTab:self.current force:YES]; }
- (void)toggleSource:(id)sender { self.current.source = !self.current.source; [self display]; [self save]; }
- (void)toggleWide:(id)sender { _wide = !_wide; [self display]; [self save]; }
- (void)toggleTheme:(id)sender { _dark = !_dark; _window.appearance = [NSAppearance appearanceNamed:_dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]; if (_visibleDocument) [self display]; else [self selectTab:_selected]; [self save]; }
- (void)togglePause:(id)sender { self.current.paused = !self.current.paused; ++self.current.generation; self.current.loading = NO; [self updateStatus]; [self save]; }
- (void)toggleSidebar:(id)sender { _sidebar.hidden = !_sidebar.hidden; [_split adjustSubviews]; if (!_sidebar.hidden) [_split setPosition:_sidebarWidth ofDividerAtIndex:0]; [self save]; }
- (void)setZoom:(double)value { self.current.zoom = std::clamp(value, 0.5, 3.0); _web.view.pageZoom = self.current.zoom; [self updateStatus]; [self save]; }
- (void)zoomIn:(id)sender { [self setZoom:self.current.zoom + 0.1]; }
- (void)zoomOut:(id)sender { [self setZoom:self.current.zoom - 0.1]; }
- (void)zoomReset:(id)sender { [self setZoom:1]; }
- (void)showSearch:(id)sender { _searchBar.hidden = NO; [_window makeFirstResponder:_search]; }
- (void)hideSearch:(id)sender { _searchBar.hidden = YES; [_window makeFirstResponder:_web.view]; }
- (void)findNext:(id)sender { if (!_search.stringValue.length) { [self showSearch:sender]; return; } [_web find:_search.stringValue backwards:NO]; }
- (void)findPrevious:(id)sender { [_web find:_search.stringValue backwards:YES]; }
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command == @selector(insertNewline:)) { if (NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) [self findPrevious:nil]; else [self findNext:nil]; return YES; } return NO;
}
- (void)followLink:(NSString *)target {
    NSURL *url = MMResolveLink(target, self.current.path); if (!url) return;
    if (url.isFileURL) {
        if (MMIsMarkdown(url.path)) { [self openPaths:@[url.path]]; self.current.fragment = url.fragment.stringByRemovingPercentEncoding ?: @""; if (_visibleDocument) [self display]; }
        else _status.stringValue = @"Markdown以外のリンクはFinderから開いてください。";
    } else [NSWorkspace.sharedWorkspace openURL:url];
}
- (void)refreshTrees {
    if (_scanCancel) _scanCancel->store(true); _scanCancel = std::make_shared<std::atomic_bool>(false);
    MMCancellation cancel = _scanCancel; NSUInteger generation = ++_scanGeneration; _scanning = YES;
    NSDictionary *previous = [_trees copy];
    NSArray *roots = [_roots copy], *excluded = [_excluded copy];
    for (NSString *root in roots) if (!_trees[root]) { MMNode *node = [MMNode new]; node.path = root; node.name = root.lastPathComponent; node.directory = YES; node.issue = @"読み込み中"; _trees[root] = node; }
    if (_outline.numberOfRows == 0 || _trees.count != previous.count) [self applyTree];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (NSString *root in roots) {
            if (cancel->load()) return;
            MMNode *node = MMScanFolder(root, excluded, cancel);
            if (MMTreesEqual(node, previous[root])) continue;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cancel->load() || generation != self.scanGeneration || ![self.roots containsObject:root]) return;
                self.trees[root] = node; [self applyTree];
            });
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (generation == self.scanGeneration) self.scanning = NO; });
    });
}
- (void)applyTree {
    _applyingTree = YES; [_outline reloadData];
    // 保存済みの展開状態だけを復元し、全フォルダの一括展開を避ける。
    for (NSInteger row = 0; row < _outline.numberOfRows; ++row) { MMNode *node = [_outline itemAtRow:row]; if (node.directory && [_expanded containsObject:node.path]) [_outline expandItem:node]; }
    for (NSInteger row = 0; row < _outline.numberOfRows; ++row) {
        MMNode *node = [_outline itemAtRow:row];
        if ([node.path isEqual:self.current.path]) { [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO]; break; }
    }
    _applyingTree = NO;
}
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(MMNode *)item { return item ? item.children.count : _roots.count; }
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(MMNode *)item { return item ? item.children[index] : _trees[_roots[index]]; }
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(MMNode *)item { return item.directory; }
- (NSView *)outlineView:(NSOutlineView *)view viewForTableColumn:(NSTableColumn *)column item:(MMNode *)item {
    NSTableCellView *cell = [view makeViewWithIdentifier:@"node" owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 240, 28)]; cell.identifier = @"node";
        NSImageView *icon = [NSImageView new]; icon.translatesAutoresizingMaskIntoConstraints = NO; [cell addSubview:icon]; cell.imageView = icon;
        NSTextField *label = Label(@""); label.translatesAutoresizingMaskIntoConstraints = NO; label.font = [NSFont systemFontOfSize:12]; [cell addSubview:label]; cell.textField = label;
        [NSLayoutConstraint activateConstraints:@[[icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2], [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor], [icon.widthAnchor constraintEqualToConstant:16], [icon.heightAnchor constraintEqualToConstant:16], [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:5], [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-5], [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
    }
    cell.textField.stringValue = item.name; cell.textField.textColor = item.issue.length ? NSColor.secondaryLabelColor : NSColor.labelColor;
    cell.imageView.image = [NSImage imageWithSystemSymbolName:item.directory ? @"folder" : @"doc.text" accessibilityDescription:item.directory ? @"フォルダ" : @"Markdown"];
    cell.imageView.contentTintColor = item.directory ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    cell.toolTip = item.issue.length ? [NSString stringWithFormat:@"%@\n%@", item.path, item.issue] : item.path; return cell;
}
- (void)treeClick:(id)sender { MMNode *node = [_outline itemAtRow:_outline.clickedRow]; if (node && !node.directory) [self openPaths:@[node.path]]; else if (node) { if ([_outline isItemExpanded:node]) [_outline collapseItem:node]; else [_outline expandItem:node]; } }
- (void)outlineViewItemDidExpand:(NSNotification *)notification { if (!_applyingTree) { MMNode *node = notification.userInfo[@"NSObject"]; if (node.path) [_expanded addObject:node.path]; [self save]; } }
- (void)outlineViewItemDidCollapse:(NSNotification *)notification { if (!_applyingTree) { MMNode *node = notification.userInfo[@"NSObject"]; if (node.path) [_expanded removeObject:node.path]; [self save]; } }
- (MMNode *)contextNode:(id)sender {
    if ([sender isKindOfClass:NSMenuItem.class]) {
        id node = [sender representedObject];
        return [node isKindOfClass:MMNode.class] ? node : nil;
    }
    return [_outline itemAtRow:_outline.selectedRow];
}
- (void)openTreeItem:(id)sender { MMNode *node = [self contextNode:sender]; if (node && !node.directory) [self openPaths:@[node.path]]; }
- (void)revealTreeItem:(id)sender { MMNode *node = [self contextNode:sender]; if (node.path.length) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:node.path]]]; }
- (void)copyTreePath:(id)sender { [self copyPath:[self contextNode:sender].path]; }
- (MMNode *)currentContextFolder:(id)sender {
    NSString *path = [self contextNode:sender].path;
    for (NSInteger row = 0; row < _outline.numberOfRows; ++row) {
        MMNode *node = [_outline itemAtRow:row];
        if (node.directory && [node.path isEqual:path]) return node;
    }
    return nil;
}
- (void)expandFolder:(id)sender { MMNode *node = [self currentContextFolder:sender]; if (node) [_outline expandItem:node expandChildren:YES]; }
- (void)collapseFolder:(id)sender { MMNode *node = [self currentContextFolder:sender]; if (node) [_outline collapseItem:node collapseChildren:YES]; }
- (void)removeFolder:(id)sender {
    MMNode *node = [self contextNode:sender]; if (!node.directory) return;
    if (![_excluded containsObject:node.path]) [_excluded addObject:node.path];
    [_roots filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *path, NSDictionary *bindings) { return !MMIsWithin(path, node.path); }]];
    for (NSString *key in [_trees.allKeys copy]) if (MMIsWithin(key, node.path)) [_trees removeObjectForKey:key];
    for (MMTab *tab in _tabs) if (MMIsWithin(tab.path, node.path)) { tab.paused = YES; ++tab.generation; tab.loading = NO; }
    [self applyTree]; [self refreshTrees]; [self restartEvents]; [self updateStatus]; [self save];
}
- (void)moveRoot:(NSInteger)delta sender:(id)sender {
    NSString *path = [self contextNode:sender].path; if (!path) return;
    NSUInteger index = [_roots indexOfObject:path]; if (index == NSNotFound) return;
    NSInteger next = (NSInteger)index + delta; if (next < 0 || next >= (NSInteger)_roots.count) return;
    [_roots exchangeObjectAtIndex:index withObjectAtIndex:next]; [self applyTree]; [self save];
}
- (void)moveRootUp:(id)sender { [self moveRoot:-1 sender:sender]; }
- (void)moveRootDown:(id)sender { [self moveRoot:1 sender:sender]; }
- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index { return 160; }
- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index { return MIN(600, split.bounds.size.width - 380); }
- (BOOL)splitView:(NSSplitView *)split shouldAdjustSizeOfSubview:(NSView *)view { return view != _sidebar; }
- (void)splitView:(NSSplitView *)split resizeSubviewsWithOldSize:(NSSize)oldSize {
    CGFloat width = _sidebar.hidden ? 0 : MIN(_sidebarWidth, MAX(160, split.bounds.size.width - 380));
    CGFloat divider = _sidebar.hidden ? 0 : split.dividerThickness;
    _sidebar.frame = NSMakeRect(0, 0, width, split.bounds.size.height);
    _web.view.frame = NSMakeRect(width + divider, 0, MAX(0, split.bounds.size.width - width - divider), split.bounds.size.height);
}
- (void)splitViewDidResizeSubviews:(NSNotification *)notification { if (!_building && !_sidebar.hidden && _sidebar.frame.size.width >= 160) _sidebarWidth = _sidebar.frame.size.width; }
- (void)stopEvents { if (_events) { FSEventStreamStop(_events); FSEventStreamInvalidate(_events); FSEventStreamRelease(_events); _events = nullptr; } }
- (void)restartEvents {
    [self stopEvents]; if (!_roots.count) return;
    FSEventStreamContext context = {0, (__bridge void *)self, nullptr, nullptr, nullptr};
    _events = FSEventStreamCreate(nullptr, Events, &context, (__bridge CFArrayRef)_roots, kFSEventStreamEventIdSinceNow, 1.0, kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot);
    if (_events) { FSEventStreamSetDispatchQueue(_events, dispatch_get_main_queue()); if (!FSEventStreamStart(_events)) [self stopEvents]; }
}
- (void)filesystemChanged:(NSArray<NSString *> *)paths {
    BOOL relevant = NO;
    for (NSString *path in paths) { BOOL excluded = NO; for (NSString *removed in _excluded) if (MMIsWithin(path, removed)) { excluded = YES; break; } if (!excluded) { relevant = YES; break; } }
    if (!relevant) return;
    NSUInteger generation = ++_eventGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (generation == self.eventGeneration) [self refreshTrees]; });
}
- (void)poll {
    [self save]; if (++_ticks % 15 == 0 && !_scanning) [self refreshTrees]; if (_checking) return; _checking = YES;
    NSMutableArray *snapshots = [NSMutableArray new]; for (MMTab *tab in _tabs) if (tab.path.length) [snapshots addObject:@{@"tab":tab, @"path":tab.path}];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableArray *stamps = [NSMutableArray new]; for (NSDictionary *row in snapshots) [stamps addObject:MMFingerprint(row[@"path"])];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.checking = NO;
            for (NSUInteger i = 0; i < snapshots.count; ++i) {
                MMTab *tab = snapshots[i][@"tab"]; if (![self.tabs containsObject:tab]) continue;
                NSString *stamp = stamps[i];
                if ([stamp isEqual:@"missing"]) { tab.issue = @"ファイルが見つかりません。表示中の本文を保持しています。"; if (tab == self.current) [self updateStatus]; }
                else if (![stamp isEqual:tab.stamp] && !tab.paused) {
                    if (tab == self.current) { if (!tab.loading) [self loadTab:tab force:YES]; } else { tab.stamp = @""; [self.cache removeObjectForKey:tab.identifier]; }
                }
            }
        });
    });
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL action = item.action;
    if (action == @selector(toggleSource:)) item.state = self.current.source ? NSControlStateValueOn : NSControlStateValueOff;
    if (action == @selector(toggleTheme:)) item.state = _dark ? NSControlStateValueOn : NSControlStateValueOff;
    if (action == @selector(toggleWide:)) item.state = _wide ? NSControlStateValueOn : NSControlStateValueOff;
    if (action == @selector(togglePause:)) item.state = self.current.paused ? NSControlStateValueOn : NSControlStateValueOff;
    if (action == @selector(reopenTab:)) return _closedTabs.count > 0;
    if (action == @selector(reveal:) || action == @selector(copyFilePath:) || action == @selector(openShiftJIS:) || action == @selector(togglePause:)) return self.current.path.length > 0;
    MMNode *node = [self contextNode:item];
    if (action == @selector(openTreeItem:)) return node && !node.directory;
    if (action == @selector(revealTreeItem:) || action == @selector(copyTreePath:)) return node.path.length > 0;
    if (action == @selector(removeFolder:) || action == @selector(expandFolder:) || action == @selector(collapseFolder:)) return node.directory;
    if (action == @selector(moveRootUp:) || action == @selector(moveRootDown:)) {
        NSUInteger index = node ? [_roots indexOfObject:node.path] : NSNotFound;
        return index != NSNotFound && (action == @selector(moveRootUp:) ? index > 0 : index + 1 < _roots.count);
    }
    return YES;
}
- (void)about:(id)sender {
    NSString *licenses = [NSString stringWithContentsOfFile:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"LICENSE.md"] encoding:NSUTF8StringEncoding error:nil] ?: @"";
    NSString *mermaid = [NSString stringWithContentsOfFile:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"THIRD_PARTY_NOTICES.txt"] encoding:NSUTF8StringEncoding error:nil] ?: @"";
    NSAlert *alert = [NSAlert new]; alert.messageText = @"MMViewer for Mac 0.1.0"; alert.informativeText = @"Markdown・Mermaid閲覧専用ビューアー\nmd4c / Mermaid / ELK / ZenUML / KaTeXを使用しています。";
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 600, 280)]; scroll.hasVerticalScroller = YES;
    NSTextView *text = [[NSTextView alloc] initWithFrame:scroll.bounds]; text.editable = NO; text.verticallyResizable = YES; text.textContainer.widthTracksTextView = YES; text.autoresizingMask = NSViewWidthSizable; text.string = [licenses stringByAppendingFormat:@"\n\n%@", mermaid]; scroll.documentView = text; alert.accessoryView = scroll;
    [alert beginSheetModalForWindow:_window completionHandler:nil];
}
@end
static void Events(ConstFSEventStreamRef stream, void *context, size_t count, void *paths, const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) { [(__bridge MMApp *)context filesystemChanged:(__bridge NSArray *)paths]; }

#ifndef MMVIEWER_TEST
int main() {
    @autoreleasepool {
        NSString *channel = [NSString stringWithFormat:@"jp.hiroyukitsunoda.MMViewer.%u", getuid()];
        MMInstance *instance = [[MMInstance alloc] initWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"jp.hiroyukitsunoda.MMViewer.lock"] channel:channel];
        if (!instance.valid) { fprintf(stderr, "MMViewer: 起動ロックを取得できません。\n"); return 1; }
        if (!instance.primary) {
            NSMutableArray *paths = [NSMutableArray new];
            NSArray *arguments = NSProcessInfo.processInfo.arguments;
            for (NSUInteger i = 1; i < arguments.count; ++i) if (![arguments[i] hasPrefix:@"-"]) {
                NSString *path = arguments[i];
                if (!path.isAbsolutePath) path = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:path];
                [paths addObject:MMNormalize(path)];
            }
            if (![instance forward:paths timeout:8]) { fprintf(stderr, "MMViewer: 起動中のウインドウに転送できませんでした。\n"); return 1; }
            return 0;
        }
        NSApplication *application = NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        MMApp *delegate = [MMApp new]; application.delegate = delegate;
        [instance receive:^(NSArray<NSString *> *paths) {
            if (delegate.window) { [delegate openPaths:paths]; [delegate.window makeKeyAndOrderFront:nil]; [application activateIgnoringOtherApps:YES]; }
            else [delegate.pendingPaths addObjectsFromArray:paths];
        }];
        [application run];
        (void)instance;
    }
    return 0;
}

#endif
