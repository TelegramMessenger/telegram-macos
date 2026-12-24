#import "LegacyDatabaseFixture.h"
#import <CryptoUtils/Crypto.h>
#import <MurMurHash32/MurMurHash32.h>

@interface LegacyEncryptionParameters: NSObject
@property (nonatomic, strong, readonly) NSData *key;
@property (nonatomic, strong, readonly) NSData *salt;
- (instancetype)initWithKey:(NSData *)key salt:(NSData *)salt;
@end

@implementation LegacyEncryptionParameters

- (instancetype)initWithKey:(NSData *)key salt:(NSData *)salt {
    self = [super init];
    if (self != nil) {
        _key = key;
        _salt = salt;
    }
    return self;
}

@end

@interface LegacyAppEncryptionParameters: NSObject
-(id)initWithPath:(NSString *)path;
-(void)applyPasscode:(NSString *)passcode;
-(LegacyEncryptionParameters *)decrypt;
+(NSString *)defaultKey;
@end

@interface LegacyAppEncryptionParameters () {
    NSString * _Nonnull _rootPath;
    NSData * _Nonnull key;
    NSData * _Nonnull iv;
}

@end

@implementation LegacyAppEncryptionParameters

-(id _Nonnull)initWithPath:(NSString * _Nonnull)path {
    self = [super init];
    if (self != nil) {
        self->_rootPath = path;
        if (![NSFileManager.defaultManager fileExistsAtPath:path]) {
            [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
        }
        [self applyPasscode:LegacyAppEncryptionParameters.defaultKey];
        [self upgradeLegacyIfNeeded];
        [self initializeIfNeeded];
    }
    return self;
}

+(NSString * _Nonnull)defaultKey {
    return @"no-matter-key";
}

-(void)applyPasscode:(NSString * _Nonnull)passcode {
    NSData *keyData = [passcode dataUsingEncoding:NSUTF8StringEncoding];
    NSData *sha512 = CryptoSHA512(keyData.bytes, keyData.length);
    self->key = [sha512 subdataWithRange:NSMakeRange(0, 32)];
    self->iv = [sha512 subdataWithRange:NSMakeRange(sha512.length - 16, 16)];
}

-(void)initializeIfNeeded {
    NSData *currentData = [NSData dataWithContentsOfFile:self.path];
    NSMutableData *resultData = nil;
    if (currentData != nil && currentData.length == 64) {
        resultData = [currentData mutableCopy];
    }
    if (resultData == nil) {
        NSMutableData *randomData = [[NSMutableData alloc] initWithLength:32 + 16];
        if (SecRandomCopyBytes(kSecRandomDefault, randomData.length, randomData.mutableBytes) != errSecSuccess) {
            arc4random_buf(randomData.mutableBytes, randomData.length);
        }
        resultData = randomData;

        int hash = murMurHash32Data(resultData);
        NSMutableData *hashData = [[NSMutableData alloc] initWithBytes:&hash length:4];
        [resultData appendData:hashData];

        while (resultData.length % 16 != 0) {
            int zero = 0;
            [resultData appendBytes:&zero length:1];
        }
        NSData *encrypted = CryptoAES(YES, self->key, self->iv, resultData);
        [encrypted writeToFile:self.path atomically:true];
    }
}

-(NSString *)path {
    return [self->_rootPath stringByAppendingPathComponent:@".tempkeyEncrypted"];
}

-(NSString *)legacyPath {
    return [self->_rootPath stringByAppendingPathComponent:@".tempkey"];
}

-(void)change:(NSString * _Nonnull)passcode {
    LegacyEncryptionParameters *parameters = [self decrypt];
    [self applyPasscode:passcode];
    [self reencrypt: parameters];

}
-(void)remove {
    LegacyEncryptionParameters *parameters = [self decrypt];
    [self applyPasscode:[LegacyAppEncryptionParameters defaultKey]];
    [self reencrypt: parameters];
}

-(NSData * _Nullable)encryptData:(NSData * _Nonnull)data {
    return CryptoAES(YES, self->key, self->iv, data);
}
-(NSData * _Nullable)decryptData:(NSData * _Nonnull)data {
    return CryptoAES(NO, self->key, self->iv, data);
}

-(void)upgradeLegacyIfNeeded {
    NSData *currentData = [NSData dataWithContentsOfFile:self.legacyPath];
    NSData *resultData = nil;
    if (currentData != nil && currentData.length == 32 + 16) {
        resultData = currentData;
    }
    if (resultData != nil) {
        int hash = murMurHash32Data(resultData);

        NSMutableData *hashData = [[NSMutableData alloc] initWithBytes:&hash length:4];


        NSData *key = [resultData subdataWithRange:NSMakeRange(0, 32)];
        NSData *salt = [resultData subdataWithRange:NSMakeRange(32, 16)];

        NSMutableData *finalData = [[NSMutableData alloc] init];

        [finalData appendData:key];
        [finalData appendData:salt];
        [finalData appendData:hashData];


        while (finalData.length % 16 != 0) {
            int zero = 0;
            [finalData appendBytes:&zero length:1];
        }

        NSData *encrypted = CryptoAES(YES, self->key, self->iv, finalData);
        [encrypted writeToFile:self.path atomically:YES];
        [[NSFileManager defaultManager] removeItemAtPath:self.legacyPath error:nil];
    }
}

-(void)reencrypt:(LegacyEncryptionParameters * _Nullable)parameters {

    if (parameters == nil) {
        [[NSFileManager defaultManager] removeItemAtPath:self.path error:nil];
        [self initializeIfNeeded];
    }

    NSMutableData *resultData = [[NSMutableData alloc] init];
    [resultData appendData:parameters.key];
    [resultData appendData:parameters.salt];

    int hash = murMurHash32Data(resultData);

    NSMutableData *hashData = [[NSMutableData alloc] initWithBytes:&hash length:4];


    NSData *key = [resultData subdataWithRange:NSMakeRange(0, 32)];
    NSData *salt = [resultData subdataWithRange:NSMakeRange(32, 16)];

    NSMutableData *finalData = [[NSMutableData alloc] init];

    [finalData appendData:key];
    [finalData appendData:salt];
    [finalData appendData:hashData];


    while (finalData.length % 16 != 0) {
        int zero = 0;
        [finalData appendBytes:&zero length:1];
    }

    NSData *encrypted = CryptoAES(YES, self->key, self->iv, finalData);
    [encrypted writeToFile:self.path atomically:YES];
}

-(BOOL)hasPasscode {
    LegacyAppEncryptionParameters *params = [[LegacyAppEncryptionParameters alloc] initWithPath:self->_rootPath];
    return [params decrypt] == nil;
}

-(LegacyEncryptionParameters * _Nullable)decrypt {
    NSData *currentData = [NSData dataWithContentsOfFile:self.path];
    NSData *decrypted = CryptoAES(NO, self->key, self->iv, currentData);
    if (decrypted == nil || decrypted.length < 32 + 16 + 4) {
        return nil;
    }

    NSData *key = [decrypted subdataWithRange:NSMakeRange(0, 32)];
    NSData *salt = [decrypted subdataWithRange:NSMakeRange(32, 16)];;

    int innerHash = 0;
    [decrypted getBytes:&innerHash range:NSMakeRange(32 + 16, 4)];

    int hash = murMurHash32Data([decrypted subdataWithRange:NSMakeRange(0, 32 + 16)]);

    if (innerHash == hash) {
        return [[LegacyEncryptionParameters alloc] initWithKey:key salt:salt];
    }

    return nil;

}

@end



NSData *LegacyDatabaseOpen(NSString *root, NSString *passcode) {
    LegacyAppEncryptionParameters *parameters = [[LegacyAppEncryptionParameters alloc] initWithPath:root];
    if (passcode != nil) { [parameters applyPasscode:passcode]; }
    LegacyEncryptionParameters *result = [parameters decrypt];
    if (result == nil) { return nil; }
    NSMutableData *data = [result.key mutableCopy];
    [data appendData:result.salt];
    return data;
}
