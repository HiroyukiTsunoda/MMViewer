#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import "Core.h"

@interface MMWeb : NSObject <WKNavigationDelegate>
@property(readonly) WKWebView *view;
@property(copy) void (^onFiles)(NSArray<NSString *> *paths);
@property(copy) void (^onLink)(NSString *target);
@property(copy) void (^onScroll)(double ratio);
@property(copy) void (^onStatus)(NSString *text);
- (instancetype)initWithResources:(NSString *)path;
- (void)display:(MMDocument *)document path:(NSString *)path source:(BOOL)source dark:(BOOL)dark wide:(BOOL)wide scroll:(double)scroll fragment:(NSString *)fragment;
- (void)find:(NSString *)query backwards:(BOOL)backwards;
@end
