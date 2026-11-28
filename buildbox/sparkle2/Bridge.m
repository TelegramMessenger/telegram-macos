#import <Foundation/Foundation.h>
#import "SUStandardVersionComparator.h"
#import "ed25519.h"

__attribute__((visibility("default"))) int TGVerifyEd25519(const unsigned char *signature, const unsigned char *bytes, size_t length, const unsigned char *key) {
    return ed25519_verify(signature, bytes, length, key);
}

int TGCompareVersions(const char *left, const char *right) {
    return (int)[[SUStandardVersionComparator defaultComparator] compareVersion:[NSString stringWithUTF8String:left] toVersion:[NSString stringWithUTF8String:right]];
}
