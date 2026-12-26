#import "Instance.h"
#include <sys/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

@implementation MMInstance {
    int _descriptor;
    NSString *_channel;
    id _observer;
}
- (instancetype)initWithPath:(NSString *)path channel:(NSString *)channel {
    if ((self = [super init])) {
        _channel = channel;
        _descriptor = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (_descriptor < 0) return self;
        struct stat info{};
        if (fstat(_descriptor, &info) != 0 || info.st_uid != getuid() || !S_ISREG(info.st_mode)) { close(_descriptor); _descriptor = -1; return self; }
        _primary = flock(_descriptor, LOCK_EX | LOCK_NB) == 0;
        _valid = _primary || errno == EWOULDBLOCK;
    } return self;
}
- (void)receive:(void (^)(NSArray<NSString *> *paths))handler {
    if (!_primary) return;
    NSString *channel = _channel;
    _observer = [NSDistributedNotificationCenter.defaultCenter addObserverForName:_channel object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
        NSDictionary *info = notification.userInfo; NSArray *paths = info[@"paths"]; NSString *reply = info[@"reply"];
        if (![paths isKindOfClass:NSArray.class] || ![reply isKindOfClass:NSString.class] || ![reply hasPrefix:[channel stringByAppendingString:@".reply."]]) return;
        for (id path in paths) if (![path isKindOfClass:NSString.class] || ![path isAbsolutePath]) return;
        handler(paths);
        [NSDistributedNotificationCenter.defaultCenter postNotificationName:reply object:nil userInfo:nil deliverImmediately:YES];
    }];
}
- (BOOL)forward:(NSArray<NSString *> *)paths timeout:(NSTimeInterval)timeout {
    if (!_valid || _primary) return NO;
    __block BOOL acknowledged = NO;
    NSString *reply = [_channel stringByAppendingFormat:@".reply.%@", NSUUID.UUID.UUIDString];
    id observer = [NSDistributedNotificationCenter.defaultCenter addObserverForName:reply object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) { acknowledged = YES; }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!acknowledged && deadline.timeIntervalSinceNow > 0) {
        [NSDistributedNotificationCenter.defaultCenter postNotificationName:_channel object:nil userInfo:@{@"paths":paths, @"reply":reply} deliverImmediately:YES];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    }
    [NSDistributedNotificationCenter.defaultCenter removeObserver:observer]; return acknowledged;
}
- (void)dealloc {
    if (_observer) [NSDistributedNotificationCenter.defaultCenter removeObserver:_observer];
    if (_descriptor >= 0) close(_descriptor);
}
@end
