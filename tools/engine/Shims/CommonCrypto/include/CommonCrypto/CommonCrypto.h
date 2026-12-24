#pragma once

#include <stddef.h>
#include <stdint.h>

typedef uint32_t CC_LONG;
typedef int32_t CCStatus;
typedef CCStatus CCCryptorStatus;
typedef uint32_t CCOperation;
typedef uint32_t CCAlgorithm;
typedef uint32_t CCMode;
typedef uint32_t CCPadding;
typedef uint32_t CCOptions;
typedef uint32_t CCModeOptions;
typedef uint32_t CCHmacAlgorithm;
typedef uint32_t CCPBKDFAlgorithm;
typedef uint32_t CCPseudoRandomAlgorithm;
typedef struct _CCCryptor *CCCryptorRef;

enum { kCCSuccess = 0 };
enum { kCCEncrypt = 0, kCCDecrypt = 1 };
enum { kCCAlgorithmAES128 = 0, kCCAlgorithmAES = 0 };
enum { kCCModeECB = 1, kCCModeCBC = 2, kCCModeCTR = 4 };
enum { ccNoPadding = 0, ccPKCS7Padding = 1 };
enum { kCCOptionPKCS7Padding = 1, kCCOptionECBMode = 2 };
enum { kCCModeOptionCTR_BE = 2 };
enum { kCCKeySizeAES128 = 16, kCCKeySizeAES256 = 32, kCCBlockSizeAES128 = 16 };
enum { kCCHmacAlgSHA1 = 0, kCCHmacAlgMD5 = 1, kCCHmacAlgSHA256 = 2, kCCHmacAlgSHA384 = 3, kCCHmacAlgSHA512 = 4 };
enum { kCCPBKDF2 = 2 };
enum { kCCPRFHmacAlgSHA1 = 1, kCCPRFHmacAlgSHA256 = 3, kCCPRFHmacAlgSHA512 = 5 };

#define CC_MD5_DIGEST_LENGTH 16
#define CC_SHA1_DIGEST_LENGTH 20
#define CC_SHA256_DIGEST_LENGTH 32
#define CC_SHA512_DIGEST_LENGTH 64

typedef struct {
    void *state;
} CCHmacContext;

void CCHmacInit(CCHmacContext *context, CCHmacAlgorithm algorithm, const void *key, size_t length);
void CCHmacUpdate(CCHmacContext *context, const void *data, size_t length);
void CCHmacFinal(CCHmacContext *context, void *out);
void CCHmac(CCHmacAlgorithm algorithm, const void *key, size_t keyLength, const void *data, size_t length, void *out);
int CCKeyDerivationPBKDF(CCPBKDFAlgorithm algorithm, const char *password, size_t passwordLength, const uint8_t *salt, size_t saltLength, CCPseudoRandomAlgorithm prf, uint32_t rounds, uint8_t *out, size_t length);
unsigned CCCalibratePBKDF(CCPBKDFAlgorithm algorithm, size_t passwordLength, size_t saltLength, CCPseudoRandomAlgorithm prf, size_t length, uint32_t milliseconds);
CCCryptorStatus CCCryptorCreate(CCOperation operation, CCAlgorithm algorithm, CCOptions options, const void *key, size_t keyLength, const void *iv, CCCryptorRef *out);
CCCryptorStatus CCCryptorCreateWithMode(CCOperation operation, CCMode mode, CCAlgorithm algorithm, CCPadding padding, const void *iv, const void *key, size_t keyLength, const void *tweak, size_t tweakLength, int rounds, CCModeOptions options, CCCryptorRef *out);
CCCryptorStatus CCCryptorUpdate(CCCryptorRef cryptor, const void *data, size_t length, void *out, size_t available, size_t *moved);
CCCryptorStatus CCCryptorFinal(CCCryptorRef cryptor, void *out, size_t available, size_t *moved);
CCCryptorStatus CCCryptorRelease(CCCryptorRef cryptor);
