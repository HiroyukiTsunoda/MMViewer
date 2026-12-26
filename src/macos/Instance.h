#import <Foundation/Foundation.h>

// ロックは終了処理が終わるまで保持し、引数の転送失敗時も第2の画面を作らない。
@interface MMInstance : NSObject
@property(readonly) BOOL primary;
@property(readonly) BOOL valid;
- (instancetype)initWithPath:(NSString *)path channel:(NSString *)channel;
- (void)receive:(void (^)(NSArray<NSString *> *paths))handler;
- (BOOL)forward:(NSArray<NSString *> *)paths timeout:(NSTimeInterval)timeout;
@end
