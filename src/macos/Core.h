#import <Foundation/Foundation.h>
#include <atomic>
#include <memory>

NS_ASSUME_NONNULL_BEGIN
using MMCancellation = std::shared_ptr<std::atomic_bool>;
constexpr NSUInteger MMMaximumDocumentBytes = 10 * 1024 * 1024;

@interface MMNode : NSObject
@property(copy) NSString *path;
@property(copy) NSString *name;
@property BOOL directory;
@property(copy) NSArray<MMNode *> *children;
@property(copy) NSString *issue;
@end

@interface MMDocument : NSObject
@property(copy) NSString *source;
@property(copy) NSString *html;
@property(copy) NSString *encoding;
@end

BOOL MMIsMarkdown(NSString *path);
BOOL MMIsWithin(NSString *path, NSString *directory);
NSString *MMNormalize(NSString *path);
NSString *MMEscape(NSString *text);
NSString *MMJSON(id object);
MMNode *MMScanFolder(NSString *path, NSArray<NSString *> *excluded, MMCancellation cancel);
MMDocument * _Nullable MMReadDocument(NSString *path, BOOL shiftJIS, NSError **error);
NSString *MMHTML(NSString *source);
BOOL MMTreesEqual(MMNode *a, MMNode *b);
NSString *MMFingerprint(NSString *path);
NSURL * _Nullable MMResolveLink(NSString *target, NSString *documentPath);
NS_ASSUME_NONNULL_END
