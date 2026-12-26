#import "Web.h"

@interface MMWebView : WKWebView
@property(copy) void (^onFiles)(NSArray<NSString *> *paths);
@end
@implementation MMWebView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return [sender.draggingPasteboard canReadObjectForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}] ? NSDragOperationCopy : NSDragOperationNone;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSArray<NSURL *> *urls = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    if (urls.count && self.onFiles) { self.onFiles([urls valueForKey:@"path"]); return YES; } return NO;
}
@end

@interface MMScheme : NSObject <WKURLSchemeHandler>
@property(copy) NSString *resources;
@property(copy) NSString *documentPath;
@property(copy) NSString *token;
@property(copy) NSData *html;
@property(strong) NSHashTable *pending;
@end

@implementation MMScheme
- (instancetype)init { if ((self = [super init])) _pending = [NSHashTable weakObjectsHashTable]; return self; }
- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)task {
    [_pending addObject:task];
    NSURL *url = task.request.URL; NSString *resources = _resources, *documentPath = _documentPath, *token = _token; NSData *html = _html;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSData *data; NSString *mime = @"text/html";
        if ([url.host isEqualToString:@"viewer"] && [url.path isEqualToString:[NSString stringWithFormat:@"/%@/index.html", token]]) data = html;
        else if ([url.host isEqualToString:@"assets"]) {
            NSString *name = url.lastPathComponent;
            if ([@[@"viewer.css", @"viewer.js", @"mermaid-bridge.js", @"renderer.js", @"index.html", @"mermaid.css"] containsObject:name]) {
                data = [NSData dataWithContentsOfFile:[resources stringByAppendingPathComponent:[name isEqual:@"mermaid.css"] ? @"index.html" : name]];
                if ([name isEqual:@"mermaid.css"]) {
                    NSString *page = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                    NSRange start = [page rangeOfString:@"<style>"], end = [page rangeOfString:@"</style>"];
                    if (start.location != NSNotFound && end.location > NSMaxRange(start)) {
                        NSString *css = [page substringWithRange:NSMakeRange(NSMaxRange(start), end.location - NSMaxRange(start))];
                        NSRange fonts = [css rangeOfString:@"@font-face"];
                        data = [(fonts.location == NSNotFound ? @"" : [css substringFromIndex:fonts.location]) dataUsingEncoding:NSUTF8StringEncoding];
                    }
                }
                if ([name.pathExtension isEqualToString:@"js"]) mime = @"application/javascript";
                if ([name.pathExtension isEqualToString:@"css"]) mime = @"text/css";
                if ([name isEqualToString:@"index.html"]) {
                    NSString *page = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                    page = [page stringByReplacingOccurrencesOfString:@"<html>" withString:@"<html lang=\"ja\">"];
                    NSString *guard = @"<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src mmviewer:; style-src 'unsafe-inline'; img-src data:; font-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'\"><script src=\"mmviewer://assets/mermaid-bridge.js\"></script>";
                    page = [page stringByReplacingOccurrencesOfString:@"<head>" withString:[@"<head>" stringByAppendingString:guard]];
                    data = [page dataUsingEncoding:NSUTF8StringEncoding];
                }
            }
        } else if ([url.host isEqualToString:@"image"] && [url.path isEqualToString:[@"/" stringByAppendingString:token]]) {
            NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
            NSString *target;
            for (NSURLQueryItem *item in components.queryItems) if ([item.name isEqualToString:@"path"]) target = item.value;
            NSURL *local = target ? MMResolveLink(target, documentPath) : nil;
            NSString *resolved = local.isFileURL ? MMNormalize(local.path) : nil;
            NSDictionary *types = @{@"png":@"image/png", @"jpg":@"image/jpeg", @"jpeg":@"image/jpeg", @"gif":@"image/gif", @"bmp":@"image/bmp", @"webp":@"image/webp"};
            mime = types[resolved.pathExtension.lowercaseString];
            // 文書のフォルダ外やシンボリックリンク経由でのファイル読み出しを防ぐ。
            if (mime && MMIsWithin(resolved, MMNormalize(documentPath.stringByDeletingLastPathComponent))) {
                NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:resolved error:nil];
                if ([attributes[NSFileType] isEqual:NSFileTypeRegular] && [attributes[NSFileSize] unsignedLongLongValue] <= 32 * 1024 * 1024) data = [NSData dataWithContentsOfFile:resolved];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![self.pending containsObject:task]) return;
            [self.pending removeObject:task];
            if (!data) { [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorResourceUnavailable userInfo:nil]]; return; }
            [task didReceiveResponse:[[NSURLResponse alloc] initWithURL:url MIMEType:mime expectedContentLength:data.length textEncodingName:[mime hasPrefix:@"image/"] ? nil : @"utf-8"]];
            [task didReceiveData:data]; [task didFinish];
        });
    });
}
- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)task { [_pending removeObject:task]; }
@end

@class MMWeb;
@interface MMRelay : NSObject <WKScriptMessageHandler>
@property(weak) MMWeb *owner;
@end
@interface MMWeb ()
@property(strong) WKWebView *view;
@property(strong) MMScheme *scheme;
@end
@implementation MMRelay
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    if (!message.frameInfo.mainFrame || ![message.body isKindOfClass:NSDictionary.class]) return;
    NSDictionary *body = message.body;
    if (![body[@"token"] isEqual:self.owner.scheme.token]) return;
    NSString *kind = body[@"kind"];
    if ([kind isEqual:@"link"] && [body[@"value"] isKindOfClass:NSString.class] && self.owner.onLink) self.owner.onLink(body[@"value"]);
    if ([kind isEqual:@"scroll"] && [body[@"value"] isKindOfClass:NSNumber.class] && self.owner.onScroll) self.owner.onScroll([body[@"value"] doubleValue]);
    if ([kind isEqual:@"status"] && [body[@"value"] isKindOfClass:NSString.class] && self.owner.onStatus) self.owner.onStatus(body[@"value"]);
}
@end
@implementation MMWeb
- (instancetype)initWithResources:(NSString *)path {
    if ((self = [super init])) {
        _scheme = [MMScheme new]; _scheme.resources = path;
        WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        [configuration setURLSchemeHandler:_scheme forURLScheme:@"mmviewer"];
        MMRelay *relay = [MMRelay new]; relay.owner = self;
        [configuration.userContentController addScriptMessageHandler:relay name:@"viewer"];
        _view = [[MMWebView alloc] initWithFrame:NSZeroRect configuration:configuration]; _view.navigationDelegate = self;
        _view.allowsBackForwardNavigationGestures = NO;
        [_view registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
        __weak MMWeb *weak = self;
        ((MMWebView *)_view).onFiles = ^(NSArray<NSString *> *paths) { if (weak.onFiles) weak.onFiles(paths); };
    }
    return self;
}
- (void)display:(MMDocument *)document path:(NSString *)path source:(BOOL)source dark:(BOOL)dark wide:(BOOL)wide scroll:(double)scroll fragment:(NSString *)fragment {
    _scheme.token = NSUUID.UUID.UUIDString; _scheme.documentPath = path;
    NSString *settings = MMEscape(MMJSON(@{@"token":_scheme.token, @"scroll":@(scroll), @"fragment":fragment ?: @"", @"dark":@(dark)}));
    NSString *body = source ? [NSString stringWithFormat:@"<pre class=\"source\"><code>%@</code></pre>", MMEscape(document.source)] : document.html;
    NSString *html = [NSString stringWithFormat:@"<!doctype html><html lang=\"ja\" class=\"%@ %@\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src mmviewer:; style-src mmviewer: 'unsafe-inline'; img-src mmviewer: data:; font-src data:; frame-src mmviewer:; connect-src 'none'; base-uri 'none'; form-action 'none'\"><link rel=\"stylesheet\" href=\"mmviewer://assets/mermaid.css\"><link rel=\"stylesheet\" href=\"mmviewer://assets/viewer.css\"><script defer src=\"mmviewer://assets/viewer.js\"></script></head><body data-settings=\"%@\"><template id=\"content\">%@</template><main id=\"document\"></main><div id=\"diagram\" hidden></div></body></html>", dark ? @"dark" : @"light", wide ? @"wide" : @"", settings, body];
    _scheme.html = [html dataUsingEncoding:NSUTF8StringEncoding];
    [_view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"mmviewer://viewer/%@/index.html", _scheme.token]]]];
}
- (void)find:(NSString *)query backwards:(BOOL)backwards {
    WKFindConfiguration *options = [WKFindConfiguration new]; options.backwards = backwards; options.wraps = YES; options.caseSensitive = NO;
    [_view findString:query withConfiguration:options completionHandler:^(WKFindResult *result) {
        if (self.onStatus) self.onStatus(query.length ? (result.matchFound ? @"一致する文字を選択しました" : @"一致する文字がありません") : @"");
    }];
}
- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = action.request.URL;
    if (action.navigationType == WKNavigationTypeLinkActivated) {
        if (self.onLink) self.onLink(url.absoluteString); decisionHandler(WKNavigationActionPolicyCancel); return;
    }
    BOOL internal = [url.scheme isEqualToString:@"mmviewer"] && (([url.host isEqualToString:@"viewer"] && [url.path containsString:self.scheme.token]) || [url.host isEqualToString:@"assets"]);
    decisionHandler(internal ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    if (self.onStatus) self.onStatus(@"表示処理が終了しました。Command+Rで読み直してください。");
}
@end
