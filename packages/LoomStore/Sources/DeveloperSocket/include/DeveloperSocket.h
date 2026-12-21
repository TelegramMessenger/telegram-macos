#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface DeveloperSocket : NSObject
@property (nonatomic, readonly) int descriptor;
- (nullable instancetype)initWithPath:(NSString *)path listening:(BOOL)listening;
- (BOOL)listen;
- (void)invalidate;
@end

FOUNDATION_EXPORT NSArray<NSString *> * _Nullable LoomDirectoryNames(int descriptor, NSInteger limit);

NS_ASSUME_NONNULL_END
