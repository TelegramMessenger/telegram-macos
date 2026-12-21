#import <Foundation/Foundation.h>
#import "SUStandardVersionComparator.h"
#import "ed25519.h"

__attribute__((visibility("default")))
@interface TelegramUpdateBridge : NSObject
+ (BOOL)telegramVerifyEd25519:(NSData *)signature data:(NSData *)data key:(NSData *)key;
+ (NSInteger)telegramCompareVersion:(NSString *)left to:(NSString *)right;
@end

@implementation TelegramUpdateBridge
+ (BOOL)telegramVerifyEd25519:(NSData *)signature data:(NSData *)data key:(NSData *)key {
    static const unsigned char empty = 0;
    if (signature.length != 64 || key.length != 32) {
        return NO;
    }
    return ed25519_verify(signature.bytes, data.length > 0 ? data.bytes : &empty, data.length, key.bytes) == 1;
}
+ (NSInteger)telegramCompareVersion:(NSString *)left to:(NSString *)right {
    return [[SUStandardVersionComparator defaultComparator] compareVersion:left toVersion:right];
}
@end
