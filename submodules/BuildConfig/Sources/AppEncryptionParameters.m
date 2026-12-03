#import <BuildConfig/BuildConfig.h>
#import <CommonCrypto/CommonCrypto.h>
#import <CryptoUtils/Crypto.h>
#import <MurMurHash32/MurMurHash32.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <stdio.h>
#import <unistd.h>

typedef NS_ENUM(NSInteger, DatabasePendingState) {
    DatabasePendingNone,
    DatabasePendingResolved,
    DatabasePendingAborted,
    DatabasePendingUndecided,
    DatabasePendingInvalid
};

static NSString *(^databaseTransactionResolver)(void);
static DatabaseDeviceKey *(^databaseDeviceKeyProvider)(NSString *, BOOL);
static BOOL databaseDeviceKeyOwner;
static NSMutableDictionary<NSString *, NSDate *> *databaseDeviceKeyCreationFailures;
static NSMutableDictionary<NSData *, NSData *> *defaultEnvelopeKeys;
static NSUInteger databaseKeyDerivations;
static const uint8_t databaseEnvelopeMagic[8] = {'T', 'G', 'K', 'E', 'Y', '0', '0', '2'};
static const uint8_t databaseDeviceBoundEnvelopeMagic[8] = {'T', 'G', 'K', 'E', 'Y', '0', '0', '3'};
static const NSUInteger databaseEnvelopeLength = 141;
static const NSUInteger databaseDeviceBoundEnvelopeLength = 145;
static const NSUInteger databaseRotatingEnvelopeLength = 193;
static const NSTimeInterval databaseDeviceKeyCreationBackoff = 60;
static const uint32_t databaseIterations = 600000;
static const uint32_t databaseMaximumIterations = 3000000;
static const NSUInteger defaultEnvelopeKeyLimit = 8;
static const uint8_t databaseFlagProtected = 1;
static const uint8_t databaseFlagRotationRequested = 2;

@implementation DatabaseDeviceKey

-(instancetype)initWithStatus:(DatabaseDeviceKeyStatus)status key:(NSData *)key {
    self = [super init];
    if (self != nil) {
        _status = status;
        _key = [key copy];
    }
    return self;
}

+(DatabaseDeviceKey *)availableKey:(NSData *)key { return [[DatabaseDeviceKey alloc] initWithStatus:DatabaseDeviceKeyStatusAvailable key:key]; }
+(DatabaseDeviceKey *)missingKey { return [[DatabaseDeviceKey alloc] initWithStatus:DatabaseDeviceKeyStatusMissing key:nil]; }
+(DatabaseDeviceKey *)unavailableKey { return [[DatabaseDeviceKey alloc] initWithStatus:DatabaseDeviceKeyStatusUnavailable key:nil]; }
+(DatabaseDeviceKey *)damagedKey { return [[DatabaseDeviceKey alloc] initWithStatus:DatabaseDeviceKeyStatusDamaged key:nil]; }

@end

static BOOL DatabaseDeviceKeyAvailable(DatabaseDeviceKey *device) {
    return device != nil && device.status == DatabaseDeviceKeyStatusAvailable && device.key.length == 32;
}

static DatabaseDeviceKeyStatus DatabaseDeviceKeyFailure(DatabaseDeviceKey *device) {
    return device == nil ? DatabaseDeviceKeyStatusUnavailable : device.status;
}

static NSData *DatabaseHMAC(NSData *key, NSData *data) {
    unsigned char result[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, key.bytes, key.length, data.bytes, data.length, result);
    return [NSData dataWithBytes:result length:sizeof(result)];
}

static NSString *DatabaseDigest(NSData *data) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger i = 0; i < sizeof(digest); i++) {
        [result appendFormat:@"%02x", digest[i]];
    }
    return result;
}

static NSData *DatabaseDerivedKey(NSString *passcode, NSData *salt, uint32_t rounds) {
    if (rounds < databaseIterations || rounds > databaseMaximumIterations || salt.length != 16) {
        return nil;
    }
    NSData *password = [passcode dataUsingEncoding:NSUTF8StringEncoding];
    if (password == nil) { return nil; }
    NSMutableData *key = [NSMutableData dataWithLength:32];
    databaseKeyDerivations += 1;
    if (CCKeyDerivationPBKDF(kCCPBKDF2, password.bytes, password.length, salt.bytes, salt.length, kCCPRFHmacAlgSHA256, rounds, key.mutableBytes, key.length) != kCCSuccess) {
        return nil;
    }
    return key;
}

static NSData *DatabaseCrypt(NSData *data, NSData *key, NSData *iv, CCOperation operation) {
    NSMutableData *result = [NSMutableData dataWithLength:data.length + kCCBlockSizeAES128];
    size_t length = 0;
    if (CCCrypt(operation, kCCAlgorithmAES, kCCOptionPKCS7Padding, key.bytes, key.length, iv.bytes, data.bytes, data.length, result.mutableBytes, result.length, &length) != kCCSuccess) {
        return nil;
    }
    result.length = length;
    return result;
}

static NSData *DatabaseRandom(NSUInteger length) {
    NSMutableData *data = [NSMutableData dataWithLength:length];
    return SecRandomCopyBytes(kSecRandomDefault, data.length, data.mutableBytes) == errSecSuccess ? data : nil;
}

static uint32_t DatabaseEnvelopeRounds(NSData *data) {
    uint32_t rounds = 0;
    [data getBytes:&rounds range:NSMakeRange(8, 4)];
    return CFSwapInt32BigToHost(rounds);
}

static BOOL DatabasePasscodeEnvelope(NSData *data) {
    return data.length == databaseEnvelopeLength && memcmp(data.bytes, databaseEnvelopeMagic, sizeof(databaseEnvelopeMagic)) == 0 && ((const uint8_t *)data.bytes)[12] <= 1;
}

static BOOL DatabaseDeviceBoundEnvelope(NSData *data) {
    if ((data.length != databaseDeviceBoundEnvelopeLength && data.length != databaseRotatingEnvelopeLength) || memcmp(data.bytes, databaseDeviceBoundEnvelopeMagic, sizeof(databaseDeviceBoundEnvelopeMagic)) != 0) { return NO; }
    uint8_t flags = ((const uint8_t *)data.bytes)[12];
    if ((flags & ~(databaseFlagProtected | databaseFlagRotationRequested)) != 0) { return NO; }
    uint32_t rounds = DatabaseEnvelopeRounds(data);
    return (flags & databaseFlagProtected) != 0 ? rounds >= databaseIterations && rounds <= databaseMaximumIterations : rounds == 0;
}

static BOOL DatabaseEnvelopeValid(NSData *data) {
    return DatabasePasscodeEnvelope(data) || DatabaseDeviceBoundEnvelope(data);
}

static NSUInteger DatabaseEnvelopeHeaderLength(NSData *data) {
    return DatabaseDeviceBoundEnvelope(data) ? 49 : 45;
}

static NSData *DatabaseEnvelopeSalt(NSData *envelope) {
    return [envelope subdataWithRange:NSMakeRange(DatabaseEnvelopeHeaderLength(envelope) - 32, 16)];
}

static NSData *DatabaseEnvelopeDeviceKeyCheck(NSData *envelope) {
    return DatabaseDeviceBoundEnvelope(envelope) ? [envelope subdataWithRange:NSMakeRange(13, 4)] : nil;
}

static BOOL DatabaseEnvelopeProtected(NSData *data) {
    return DatabaseEnvelopeValid(data) && (((const uint8_t *)data.bytes)[12] & databaseFlagProtected) != 0;
}

static BOOL DatabaseEnvelopeRotationRequested(NSData *data) {
    return DatabaseDeviceBoundEnvelope(data) && (((const uint8_t *)data.bytes)[12] & databaseFlagRotationRequested) != 0;
}

static NSData *DatabaseLegacyDigest(NSString *passcode) {
    NSData *password = [passcode dataUsingEncoding:NSUTF8StringEncoding];
    return password != nil && password.length <= INT_MAX ? CryptoSHA512(password.bytes, (int)password.length) : nil;
}

static NSData *DatabaseOpenLegacy(NSData *data, NSData *digest) {
    if (data.length != 64 || digest.length != 64) { return nil; }
    NSData *plain = CryptoAES(NO, [digest subdataWithRange:NSMakeRange(0, 32)], [digest subdataWithRange:NSMakeRange(48, 16)], data);
    if (plain.length != 64) { return nil; }
    const uint8_t *bytes = plain.bytes;
    uint8_t padding = 0;
    for (NSUInteger i = 52; i < 64; i++) { padding |= bytes[i]; }
    if (padding != 0) { return nil; }
    int32_t storedHash = 0;
    [plain getBytes:&storedHash range:NSMakeRange(48, 4)];
    NSData *payload = [plain subdataWithRange:NSMakeRange(0, 48)];
    return murMurHash32Data(payload) == storedHash ? payload : nil;
}

static AppPasscodeState DatabaseEnvelopePasscodeState(NSData *envelope) {
    if (DatabaseEnvelopeValid(envelope)) { return DatabaseEnvelopeProtected(envelope) ? AppPasscodeStateSet : AppPasscodeStateNotSet; }
    if (envelope.length == 64) { return DatabaseOpenLegacy(envelope, DatabaseLegacyDigest(AppEncryptionParameters.defaultKey)) != nil ? AppPasscodeStateNotSet : AppPasscodeStateSet; }
    return AppPasscodeStateUnknown;
}

static NSData *DatabaseEnvelopeKey(NSData *data, NSString *passcode) {
    if (!DatabaseEnvelopeProtected(data) && !DatabasePasscodeEnvelope(data)) { return nil; }
    return DatabaseDerivedKey(passcode, DatabaseEnvelopeSalt(data), DatabaseEnvelopeRounds(data));
}

static NSData *DatabaseDeviceBoundKey(NSData *deviceKey, NSData *passcodeKey) {
    if (deviceKey.length != 32 || (passcodeKey != nil && passcodeKey.length != 32)) { return nil; }
    NSMutableData *input = [[@"telegram.database.kek.v3" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    if (passcodeKey != nil) { [input appendData:passcodeKey]; }
    return DatabaseHMAC(deviceKey, input);
}

static NSData *DatabaseDeviceKeyCheck(NSData *deviceKey) {
    if (deviceKey.length != 32) { return nil; }
    return [DatabaseHMAC(deviceKey, [@"telegram.database.device-key-check.v3" dataUsingEncoding:NSUTF8StringEncoding]) subdataWithRange:NSMakeRange(0, 4)];
}

static BOOL DatabaseDeviceKeyMatches(NSData *envelope, NSData *deviceKey) {
    NSData *check = DatabaseDeviceKeyCheck(deviceKey);
    return check != nil && [check isEqualToData:DatabaseEnvelopeDeviceKeyCheck(envelope)];
}

static NSData *DatabaseOpenWithKey(NSData *data, NSData *key) {
    if (!DatabaseEnvelopeValid(data) || key.length != 32) { return nil; }
    NSData *macKey = DatabaseHMAC(key, [@"telegram.database.authentication.v2" dataUsingEncoding:NSUTF8StringEncoding]);
    NSData *expected = DatabaseHMAC(macKey, [data subdataWithRange:NSMakeRange(0, data.length - 32)]);
    const uint8_t *actual = (const uint8_t *)data.bytes + data.length - 32;
    const uint8_t *expectedBytes = expected.bytes;
    uint8_t difference = 0;
    for (NSUInteger i = 0; i < 32; i++) { difference |= actual[i] ^ expectedBytes[i]; }
    if (difference != 0) { return nil; }
    NSData *encryptionKey = DatabaseHMAC(key, [@"telegram.database.encryption.v2" dataUsingEncoding:NSUTF8StringEncoding]);
    NSUInteger header = DatabaseEnvelopeHeaderLength(data);
    NSUInteger ciphertextLength = data.length - header - 32;
    NSData *plain = DatabaseCrypt([data subdataWithRange:NSMakeRange(header, ciphertextLength)], encryptionKey, [data subdataWithRange:NSMakeRange(header - 16, 16)], kCCDecrypt);
    return plain.length == ciphertextLength - kCCBlockSizeAES128 ? plain : nil;
}

static NSData *DatabaseOpen(NSData *data, NSString *passcode) {
    return data.length == 64 ? DatabaseOpenLegacy(data, DatabaseLegacyDigest(passcode)) : DatabaseOpenWithKey(data, DatabaseEnvelopeKey(data, passcode));
}

static void DatabaseRememberDefaultEnvelopeKey(NSData *envelope, NSData *key) {
    if (envelope == nil || key == nil) { return; }
    if (defaultEnvelopeKeys == nil) { defaultEnvelopeKeys = [NSMutableDictionary dictionary]; }
    if (defaultEnvelopeKeys[envelope] == nil && defaultEnvelopeKeys.count >= defaultEnvelopeKeyLimit) { [defaultEnvelopeKeys removeAllObjects]; }
    defaultEnvelopeKeys[[envelope copy]] = key;
}

static NSData *DatabaseDefaultEnvelopeKey(NSData *envelope) {
    if (!DatabasePasscodeEnvelope(envelope) || DatabaseEnvelopeProtected(envelope)) { return nil; }
    NSData *key = defaultEnvelopeKeys[envelope];
    if (key == nil) {
        key = DatabaseEnvelopeKey(envelope, AppEncryptionParameters.defaultKey);
        if (DatabaseOpenWithKey(envelope, key) == nil) { return nil; }
        DatabaseRememberDefaultEnvelopeKey(envelope, key);
    }
    return key;
}

static NSData *DatabaseSeal(NSData *plain, NSString *passcode, NSData **derivedKey) {
    if (plain.length != 48) { return nil; }
    NSMutableData *salt = [NSMutableData dataWithLength:16];
    NSMutableData *iv = [NSMutableData dataWithLength:16];
    if (SecRandomCopyBytes(kSecRandomDefault, salt.length, salt.mutableBytes) != errSecSuccess || SecRandomCopyBytes(kSecRandomDefault, iv.length, iv.mutableBytes) != errSecSuccess) { return nil; }
    NSData *key = DatabaseDerivedKey(passcode, salt, databaseIterations);
    if (key == nil) { return nil; }
    NSData *encryptionKey = DatabaseHMAC(key, [@"telegram.database.encryption.v2" dataUsingEncoding:NSUTF8StringEncoding]);
    NSData *ciphertext = DatabaseCrypt(plain, encryptionKey, iv, kCCEncrypt);
    if (ciphertext == nil) { return nil; }
    NSMutableData *result = [NSMutableData dataWithBytes:databaseEnvelopeMagic length:sizeof(databaseEnvelopeMagic)];
    uint32_t rounds = CFSwapInt32HostToBig(databaseIterations);
    uint8_t protected = ![passcode isEqualToString:AppEncryptionParameters.defaultKey];
    [result appendBytes:&rounds length:sizeof(rounds)];
    [result appendBytes:&protected length:sizeof(protected)];
    [result appendData:salt];
    [result appendData:iv];
    [result appendData:ciphertext];
    [result appendData:DatabaseHMAC(DatabaseHMAC(key, [@"telegram.database.authentication.v2" dataUsingEncoding:NSUTF8StringEncoding]), result)];
    if (![DatabaseOpenWithKey(result, key) isEqualToData:plain]) { return nil; }
    if (!protected) { DatabaseRememberDefaultEnvelopeKey(result, key); }
    if (derivedKey != NULL) { *derivedKey = key; }
    return result;
}

static NSData *DatabaseSealDeviceBound(NSData *payload, uint8_t flags, uint32_t rounds, NSData *keyCheck, NSData *salt, NSData *key) {
    if ((payload.length != 48 && payload.length != 96) || keyCheck.length != 4 || salt.length != 16 || key.length != 32) { return nil; }
    NSData *iv = DatabaseRandom(16);
    if (iv == nil) { return nil; }
    NSData *ciphertext = DatabaseCrypt(payload, DatabaseHMAC(key, [@"telegram.database.encryption.v2" dataUsingEncoding:NSUTF8StringEncoding]), iv, kCCEncrypt);
    if (ciphertext == nil) { return nil; }
    NSMutableData *result = [NSMutableData dataWithBytes:databaseDeviceBoundEnvelopeMagic length:sizeof(databaseDeviceBoundEnvelopeMagic)];
    uint32_t storedRounds = CFSwapInt32HostToBig(rounds);
    [result appendBytes:&storedRounds length:sizeof(storedRounds)];
    [result appendBytes:&flags length:sizeof(flags)];
    [result appendData:keyCheck];
    [result appendData:salt];
    [result appendData:iv];
    [result appendData:ciphertext];
    [result appendData:DatabaseHMAC(DatabaseHMAC(key, [@"telegram.database.authentication.v2" dataUsingEncoding:NSUTF8StringEncoding]), result)];
    if (!DatabaseDeviceBoundEnvelope(result) || ![DatabaseOpenWithKey(result, key) isEqualToData:payload]) { return nil; }
    return result;
}

static DeviceSpecificEncryptionParameters *DatabaseParameters(NSData *plain) {
    if (plain.length != 48 && plain.length != 96) { return nil; }
    DeviceSpecificEncryptionParameters *result = [[DeviceSpecificEncryptionParameters alloc] init];
    result.key = [plain subdataWithRange:NSMakeRange(0, 32)];
    result.salt = [plain subdataWithRange:NSMakeRange(32, 16)];
    if (plain.length == 96) {
        result.previousKey = [plain subdataWithRange:NSMakeRange(48, 32)];
        result.previousSalt = [plain subdataWithRange:NSMakeRange(80, 16)];
    }
    return result;
}

static NSData *DatabaseRead(NSString *path) {
    int descriptor = open(path.fileSystemRepresentation, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC);
    if (descriptor < 0) { return nil; }
    struct stat attributes;
    if (fstat(descriptor, &attributes) != 0 || !S_ISREG(attributes.st_mode) || attributes.st_size < 0 || attributes.st_size > 16384) {
        close(descriptor);
        return nil;
    }
    NSMutableData *result = [NSMutableData dataWithLength:(NSUInteger)attributes.st_size];
    NSUInteger offset = 0;
    while (offset < result.length) {
        ssize_t count = read(descriptor, (uint8_t *)result.mutableBytes + offset, result.length - offset);
        if (count < 0 && errno == EINTR) { continue; }
        if (count <= 0) { close(descriptor); return nil; }
        offset += count;
    }
    uint8_t extra;
    ssize_t trailing;
    do { trailing = read(descriptor, &extra, 1); } while (trailing < 0 && errno == EINTR);
    close(descriptor);
    return trailing == 0 ? result : nil;
}

static BOOL DatabaseExists(NSString *path) {
    struct stat attributes;
    return lstat(path.fileSystemRepresentation, &attributes) == 0 || errno != ENOENT;
}

static BOOL DatabaseSynchronizeDirectory(NSString *path) {
    int descriptor = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (descriptor < 0) { return NO; }
    BOOL success = fsync(descriptor) == 0;
    close(descriptor);
    return success;
}

static BOOL DatabaseWrite(NSData *data, NSString *path) {
    if (data == nil) { return NO; }
    NSString *temporary = [path stringByAppendingFormat:@".writing-%@", NSUUID.UUID.UUIDString];
    int descriptor = open(temporary.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR);
    if (descriptor < 0) { return NO; }
    NSUInteger offset = 0;
    BOOL success = YES;
    while (offset < data.length) {
        ssize_t count = write(descriptor, (const uint8_t *)data.bytes + offset, data.length - offset);
        if (count < 0 && errno == EINTR) { continue; }
        if (count <= 0) { success = NO; break; }
        offset += count;
    }
    if (success) { success = fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0; }
    close(descriptor);
    if (success) { success = [DatabaseRead(temporary) isEqualToData:data]; }
    if (success) { success = rename(temporary.fileSystemRepresentation, path.fileSystemRepresentation) == 0; }
    if (!success) { unlink(temporary.fileSystemRepresentation); }
    if (success) {
        int directory = open(path.stringByDeletingLastPathComponent.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
        if (directory >= 0) {
            if (fcntl(directory, F_FULLFSYNC) != 0) { fsync(directory); }
            close(directory);
        }
    }
    return success;
}

@interface AppEncryptionParameters ()
@property (nonatomic, copy) NSString *rootPath;
@property (nonatomic, copy) NSDictionary<NSData *, NSData *> *envelopeKeys;
@property (nonatomic, copy) NSData *legacyDigest;
@property (nonatomic, copy) NSData *authorizedLegacyEnvelope;
@property (nonatomic, copy) NSString *authorizedLegacyPlainDigest;
@property (nonatomic, copy) NSData *migrationEnvelope;
@property (nonatomic, copy) NSData *resolvedEnvelope;
@property (nonatomic, copy) NSData *undecidedEnvelope;
@property (nonatomic) BOOL usesDefaultPasscode;
@property (nonatomic) BOOL readOnlyAccess;
@property (nonatomic, copy) NSData *heldDeviceKey;
@property (nonatomic, strong) DatabaseDeviceKey *operationDeviceKey;
@end

@implementation AppEncryptionParameters

+(NSString *)defaultKey { return @"no-matter-key"; }

+(void)setTransactionResolver:(NSString *(^)(void))resolver {
    @synchronized (AppEncryptionParameters.class) { databaseTransactionResolver = [resolver copy]; }
}

+(NSUInteger)keyDerivationCount {
    @synchronized (AppEncryptionParameters.class) { return databaseKeyDerivations; }
}

+(void)setDeviceKeyProvider:(DatabaseDeviceKey *(^)(NSString *, BOOL))provider owner:(BOOL)owner {
    @synchronized (AppEncryptionParameters.class) {
        databaseDeviceKeyProvider = [provider copy];
        databaseDeviceKeyOwner = provider != nil && owner;
        databaseDeviceKeyCreationFailures = nil;
    }
}

+(DatabaseDeviceKey *)deviceKeyForPath:(NSString *)path create:(BOOL)create {
    DatabaseDeviceKey *(^provider)(NSString *, BOOL) = databaseDeviceKeyProvider;
    if (provider == nil) { return nil; }
    DatabaseDeviceKey *result = provider(path, create && databaseDeviceKeyOwner);
    if (result == nil) { return [DatabaseDeviceKey unavailableKey]; }
    if (result.status == DatabaseDeviceKeyStatusAvailable && result.key.length != 32) { return [DatabaseDeviceKey damagedKey]; }
    return result;
}

+(DeviceSpecificEncryptionParameters *)accountsMetadataEncryptionWithPath:(NSString *)path status:(DatabaseDeviceKeyStatus *)status {
    @synchronized (AppEncryptionParameters.class) {
        DatabaseDeviceKey *device = [self deviceKeyForPath:path create:NO];
        if (status != NULL) { *status = DatabaseDeviceKeyFailure(device); }
        if (!DatabaseDeviceKeyAvailable(device)) { return nil; }
        DeviceSpecificEncryptionParameters *result = [[DeviceSpecificEncryptionParameters alloc] init];
        result.key = DatabaseHMAC(device.key, [@"telegram.accounts-metadata.v1" dataUsingEncoding:NSUTF8StringEncoding]);
        result.salt = [DatabaseHMAC(device.key, [@"telegram.accounts-metadata.salt.v1" dataUsingEncoding:NSUTF8StringEncoding]) subdataWithRange:NSMakeRange(0, 16)];
        return result;
    }
}

-(NSString *)path { return [self.rootPath stringByAppendingPathComponent:@".tempkeyEncrypted.v2"]; }
-(NSString *)legacyEncryptedPath { return [self.rootPath stringByAppendingPathComponent:@".tempkeyEncrypted"]; }
-(NSString *)legacyPath { return [self.rootPath stringByAppendingPathComponent:@".tempkey"]; }
-(NSString *)pendingPath { return [self.rootPath stringByAppendingPathComponent:@".tempkeyEncrypted.pending"]; }

-(NSData *)currentEnvelopeLocked {
    return DatabaseExists(self.path) ? DatabaseRead(self.path) : DatabaseRead(self.legacyEncryptedPath);
}

-(void)clearCredentialsLocked {
    self.envelopeKeys = @{};
    self.legacyDigest = nil;
    self.authorizedLegacyEnvelope = nil;
    self.authorizedLegacyPlainDigest = nil;
    self.migrationEnvelope = nil;
    self.resolvedEnvelope = nil;
    self.undecidedEnvelope = nil;
    self.usesDefaultPasscode = NO;
    self.heldDeviceKey = nil;
    self.operationDeviceKey = nil;
}

-(DatabaseDeviceKey *)deviceKeyLocked:(BOOL)create {
    if (self.heldDeviceKey != nil) { return [DatabaseDeviceKey availableKey:self.heldDeviceKey]; }
    if (databaseDeviceKeyProvider == nil) { return nil; }
    BOOL creating = create && databaseDeviceKeyOwner;
    DatabaseDeviceKey *previous = self.operationDeviceKey;
    if (previous != nil && !(creating && previous.status == DatabaseDeviceKeyStatusMissing)) { return previous; }
    NSDate *failure = databaseDeviceKeyCreationFailures[self.rootPath];
    if (creating && failure != nil && -failure.timeIntervalSinceNow < databaseDeviceKeyCreationBackoff) { return [DatabaseDeviceKey unavailableKey]; }
    DatabaseDeviceKey *result = [AppEncryptionParameters deviceKeyForPath:self.rootPath create:creating];
    self.operationDeviceKey = result;
    if (DatabaseDeviceKeyAvailable(result)) {
        self.heldDeviceKey = result.key;
        [databaseDeviceKeyCreationFailures removeObjectForKey:self.rootPath];
    } else if (creating) {
        if (databaseDeviceKeyCreationFailures == nil) { databaseDeviceKeyCreationFailures = [NSMutableDictionary dictionary]; }
        databaseDeviceKeyCreationFailures[self.rootPath] = [NSDate date];
    }
    return result;
}

-(BOOL)hasDeviceBoundEnvelopeLocked {
    if (DatabaseDeviceBoundEnvelope([self currentEnvelopeLocked])) { return YES; }
    NSData *data = DatabaseRead(self.pendingPath);
    id pending = data == nil ? nil : [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil];
    return [pending isKindOfClass:NSDictionary.class] && [pending[@"envelope"] isKindOfClass:NSData.class] && DatabaseDeviceBoundEnvelope(pending[@"envelope"]);
}

-(NSData *)envelopeKeyLocked:(NSData *)envelope passcode:(NSString *)passcode {
    BOOL isDefault = [passcode isEqualToString:AppEncryptionParameters.defaultKey];
    if (DatabasePasscodeEnvelope(envelope)) {
        return isDefault ? DatabaseDefaultEnvelopeKey(envelope) : DatabaseEnvelopeKey(envelope, passcode);
    }
    if (!DatabaseDeviceBoundEnvelope(envelope) || DatabaseEnvelopeProtected(envelope) == isDefault) { return nil; }
    DatabaseDeviceKey *device = [self deviceKeyLocked:NO];
    if (!DatabaseDeviceKeyAvailable(device) || !DatabaseDeviceKeyMatches(envelope, device.key)) { return nil; }
    NSData *passcodeKey = nil;
    if (!isDefault) {
        passcodeKey = DatabaseEnvelopeKey(envelope, passcode);
        if (passcodeKey == nil) { return nil; }
    }
    return DatabaseDeviceBoundKey(device.key, passcodeKey);
}

-(NSData *)sealLocked:(NSData *)payload passcode:(NSString *)passcode flags:(uint8_t)flags key:(NSData **)derivedKey {
    BOOL deviceBound = [self hasDeviceBoundEnvelopeLocked];
    DatabaseDeviceKey *device = databaseDeviceKeyOwner || deviceBound ? [self deviceKeyLocked:!deviceBound] : nil;
    if (DatabaseDeviceKeyAvailable(device)) {
        BOOL protected = ![passcode isEqualToString:AppEncryptionParameters.defaultKey];
        NSData *salt = DatabaseRandom(16);
        if (salt == nil) { return nil; }
        uint32_t rounds = protected ? databaseIterations : 0;
        NSData *passcodeKey = protected ? DatabaseDerivedKey(passcode, salt, rounds) : nil;
        if (protected && passcodeKey == nil) { return nil; }
        NSData *key = DatabaseDeviceBoundKey(device.key, passcodeKey);
        NSData *envelope = DatabaseSealDeviceBound(payload, (protected ? databaseFlagProtected : 0) | (flags & databaseFlagRotationRequested), rounds, DatabaseDeviceKeyCheck(device.key), salt, key);
        if (envelope != nil && derivedKey != NULL) { *derivedKey = key; }
        return envelope;
    }
    if (deviceBound || payload.length != 48) { return nil; }
    return DatabaseSeal(payload, passcode, derivedKey);
}

-(NSData *)upgradedEnvelopeLocked:(NSData *)envelope plain:(NSData *)plain key:(NSData **)derivedKey {
    if (!databaseDeviceKeyOwner || !DatabasePasscodeEnvelope(envelope) || plain.length != 48 || DatabaseExists(self.pendingPath)) { return nil; }
    NSData *passcodeKey = self.envelopeKeys[envelope];
    if (![DatabaseOpenWithKey(envelope, passcodeKey) isEqualToData:plain]) { return nil; }
    DatabaseDeviceKey *device = [self deviceKeyLocked:YES];
    if (!DatabaseDeviceKeyAvailable(device)) { return nil; }
    BOOL protected = DatabaseEnvelopeProtected(envelope);
    NSData *salt = protected ? DatabaseEnvelopeSalt(envelope) : DatabaseRandom(16);
    NSData *key = DatabaseDeviceBoundKey(device.key, protected ? passcodeKey : nil);
    NSData *result = DatabaseSealDeviceBound(plain, (protected ? databaseFlagProtected : 0) | databaseFlagRotationRequested, protected ? DatabaseEnvelopeRounds(envelope) : 0, DatabaseDeviceKeyCheck(device.key), salt, key);
    if (result != nil && derivedKey != NULL) { *derivedKey = key; }
    return result;
}

-(void)rememberEnvelopeLocked:(NSData *)envelope key:(NSData *)key {
    if (envelope == nil || key == nil) { return; }
    NSMutableDictionary *keys = [self.envelopeKeys mutableCopy] ?: [NSMutableDictionary dictionary];
    keys[envelope] = key;
    self.envelopeKeys = keys;
}

-(NSData *)authenticateEnvelopeLocked:(NSData *)envelope passcode:(NSString *)passcode {
    NSData *key = [self envelopeKeyLocked:envelope passcode:passcode];
    NSData *plain = DatabaseOpenWithKey(envelope, key);
    if (plain != nil) { [self rememberEnvelopeLocked:envelope key:key]; }
    return plain;
}

-(NSData *)openEnvelopeLocked:(NSData *)envelope {
    if (envelope == nil) { return nil; }
    if (envelope.length == 64) {
        return [envelope isEqualToData:self.authorizedLegacyEnvelope] ? DatabaseOpenLegacy(envelope, self.legacyDigest) : nil;
    }
    NSData *key = self.envelopeKeys[envelope];
    if (key == nil && self.usesDefaultPasscode && DatabaseDeviceBoundEnvelope(envelope) && !DatabaseEnvelopeProtected(envelope)) {
        return [self authenticateEnvelopeLocked:envelope passcode:AppEncryptionParameters.defaultKey];
    }
    return DatabaseOpenWithKey(envelope, key);
}

-(void)configureCredentialsLocked:(NSString *)passcode {
    [self clearCredentialsLocked];
    self.usesDefaultPasscode = [passcode isEqualToString:AppEncryptionParameters.defaultKey];
    NSData *current = [self currentEnvelopeLocked];
    NSData *plain = [self authenticateEnvelopeLocked:current passcode:passcode];
    if (current.length == 64) {
        NSData *digest = DatabaseLegacyDigest(passcode);
        plain = DatabaseOpenLegacy(current, digest);
        if (plain != nil) {
            self.legacyDigest = digest;
            self.authorizedLegacyEnvelope = current;
        }
    } else if (current == nil && !DatabaseExists(self.path) && !DatabaseExists(self.legacyEncryptedPath) && self.usesDefaultPasscode) {
        NSData *legacy = DatabaseRead(self.legacyPath);
        if (legacy.length == 48) {
            plain = legacy;
            self.authorizedLegacyPlainDigest = DatabaseDigest(legacy);
        }
    }
    NSData *pendingData = DatabaseRead(self.pendingPath);
    id pending = pendingData == nil ? nil : [NSPropertyListSerialization propertyListWithData:pendingData options:NSPropertyListImmutable format:nil error:nil];
    if ([pending isKindOfClass:NSDictionary.class] && [pending[@"envelope"] isKindOfClass:NSData.class]) {
        [self authenticateEnvelopeLocked:pending[@"envelope"] passcode:passcode];
    }
    if (plain != nil) {
        if (DatabaseEnvelopeValid(current)) {
            self.migrationEnvelope = current;
            if (!self.readOnlyAccess && DatabaseExists(self.path) && !DatabaseExists(self.pendingPath) && ![self legacyGuardInstalledLocked]) {
                NSData *digest = [self hasLegacyCiphertextLocked] ? DatabaseLegacyDigest(passcode) : nil;
                [self installLegacyGuardLocked:plain envelope:current legacyDigest:digest];
            }
        } else {
            NSData *key = nil;
            NSData *envelope = [self sealLocked:plain passcode:passcode flags:databaseFlagRotationRequested key:&key];
            [self rememberEnvelopeLocked:envelope key:key];
            self.migrationEnvelope = envelope;
        }
    }
}

-(void)adoptEnvelopeLocked:(NSData *)envelope key:(NSData *)key passcode:(NSString *)passcode {
    [self clearCredentialsLocked];
    self.usesDefaultPasscode = [passcode isEqualToString:AppEncryptionParameters.defaultKey];
    [self rememberEnvelopeLocked:envelope key:key];
    self.migrationEnvelope = envelope;
}

-(BOOL)legacyGuardInstalledLocked {
    struct stat attributes;
    if (lstat(self.legacyEncryptedPath.fileSystemRepresentation, &attributes) != 0 || !S_ISDIR(attributes.st_mode)) { return NO; }
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.rootPath error:nil];
    if (entries == nil) { return NO; }
    for (NSString *entry in entries) {
        if ([entry hasPrefix:@".tempkeyEncrypted.guard-"]) { return NO; }
    }
    return YES;
}

-(BOOL)hasLegacyCiphertextLocked {
    if (DatabaseRead(self.legacyEncryptedPath).length == 64) { return YES; }
    for (NSString *entry in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.rootPath error:nil]) {
        if ([entry hasPrefix:@".tempkeyEncrypted.guard-"] && DatabaseRead([self.rootPath stringByAppendingPathComponent:entry]).length == 64) { return YES; }
    }
    return NO;
}

-(BOOL)installLegacyGuardLocked:(NSData *)plain envelope:(NSData *)envelope legacyDigest:(NSData *)legacyDigest {
    if (![DatabaseRead(self.path) isEqualToData:envelope] || !DatabaseSynchronizeDirectory(self.rootPath)) { return NO; }
    struct stat attributes;
    if (lstat(self.legacyEncryptedPath.fileSystemRepresentation, &attributes) == 0) {
        if (!S_ISDIR(attributes.st_mode)) {
            if (!S_ISREG(attributes.st_mode)) { return NO; }
            NSString *staged = [self.legacyEncryptedPath stringByAppendingFormat:@".guard-%@", NSUUID.UUID.UUIDString];
            if (mkdir(staged.fileSystemRepresentation, S_IRWXU) != 0) { return NO; }
            if (renamex_np(staged.fileSystemRepresentation, self.legacyEncryptedPath.fileSystemRepresentation, RENAME_SWAP) != 0) {
                rmdir(staged.fileSystemRepresentation);
                return NO;
            }
        }
    } else if (errno != ENOENT || mkdir(self.legacyEncryptedPath.fileSystemRepresentation, S_IRWXU) != 0) {
        return NO;
    }
    if (!DatabaseSynchronizeDirectory(self.rootPath)) { return YES; }
    for (NSString *entry in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.rootPath error:nil]) {
        if (![entry hasPrefix:@".tempkeyEncrypted.guard-"]) { continue; }
        NSString *path = [self.rootPath stringByAppendingPathComponent:entry];
        if (lstat(path.fileSystemRepresentation, &attributes) != 0) { continue; }
        if (S_ISDIR(attributes.st_mode)) {
            rmdir(path.fileSystemRepresentation);
        } else if (S_ISREG(attributes.st_mode)) {
            NSData *staged = DatabaseRead(path);
            if ([DatabaseOpenLegacy(staged, legacyDigest) isEqualToData:plain] || [[self openEnvelopeLocked:staged] isEqualToData:plain]) {
                unlink(path.fileSystemRepresentation);
            }
        }
    }
    DatabaseSynchronizeDirectory(self.rootPath);
    return YES;
}

-(BOOL)prepareStorageLocked:(NSData *)plain {
    if (self.readOnlyAccess) { return NO; }
    NSData *envelope = DatabaseRead(self.path);
    if (!DatabaseEnvelopeValid(envelope) || ![[self openEnvelopeLocked:envelope] isEqualToData:plain]) {
        if (DatabaseExists(self.pendingPath)) { return NO; }
        envelope = self.migrationEnvelope;
        if (![[self openEnvelopeLocked:envelope] isEqualToData:plain] || !DatabaseWrite(envelope, self.path) || ![[self openEnvelopeLocked:DatabaseRead(self.path)] isEqualToData:plain]) { return NO; }
    }
    NSData *upgradedKey = nil;
    NSData *upgraded = [self upgradedEnvelopeLocked:envelope plain:plain key:&upgradedKey];
    if (upgraded != nil && DatabaseWrite(upgraded, self.path)) {
        [self rememberEnvelopeLocked:upgraded key:upgradedKey];
        if ([[self openEnvelopeLocked:DatabaseRead(self.path)] isEqualToData:plain]) {
            self.migrationEnvelope = upgraded;
            envelope = upgraded;
        }
    }
    self.authorizedLegacyEnvelope = nil;
    self.authorizedLegacyPlainDigest = nil;
    BOOL guarded = [self legacyGuardInstalledLocked] || [self installLegacyGuardLocked:plain envelope:envelope legacyDigest:self.legacyDigest];
    if (guarded) { self.legacyDigest = nil; }
    if (guarded && [DatabaseRead(self.legacyPath) isEqualToData:plain]) { unlink(self.legacyPath.fileSystemRepresentation); }
    return guarded;
}

-(id)locked:(id (^)(void))operation {
    return [self locked:operation allowReadOnly:NO];
}

-(id)locked:(id (^)(void))operation allowReadOnly:(BOOL)allowReadOnly {
    @synchronized (AppEncryptionParameters.class) {
        NSString *path = [self.rootPath stringByAppendingPathComponent:@".tempkeyEncrypted.lock"];
        int descriptor = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR);
        if (descriptor < 0) {
            int failure = errno;
            if (allowReadOnly && (failure == EACCES || failure == EROFS) && !DatabaseExists(path) && !DatabaseExists(self.pendingPath)) {
                self.readOnlyAccess = YES;
                self.operationDeviceKey = nil;
                @try { return operation(); }
                @finally { self.readOnlyAccess = NO; self.operationDeviceKey = nil; }
            }
            return nil;
        }
        if (flock(descriptor, LOCK_EX) != 0) { close(descriptor); return nil; }
        self.operationDeviceKey = nil;
        @try { return operation(); }
        @finally { self.operationDeviceKey = nil; flock(descriptor, LOCK_UN); close(descriptor); }
    }
}

-(BOOL)resolvePendingLocked {
    DatabasePendingState state = [self resolvePendingStateLocked];
    return state == DatabasePendingNone || state == DatabasePendingResolved;
}

-(DatabasePendingState)resolvePendingStateLocked {
    self.resolvedEnvelope = nil;
    self.undecidedEnvelope = nil;
    if (!DatabaseExists(self.pendingPath)) { return DatabasePendingNone; }
    NSData *data = DatabaseRead(self.pendingPath);
    NSDictionary *pending = data == nil ? nil : [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil];
    if (![pending isKindOfClass:NSDictionary.class] || ![pending[@"id"] isKindOfClass:NSString.class] || ![pending[@"envelope"] isKindOfClass:NSData.class] || ![pending[@"source"] isKindOfClass:NSString.class]) { return DatabasePendingInvalid; }
    NSData *envelope = pending[@"envelope"];
    if (!DatabaseEnvelopeValid(envelope) || ![pending[@"id"] hasSuffix:[@":" stringByAppendingString:DatabaseDigest(envelope)]]) { return DatabasePendingInvalid; }
    NSData *current = [self currentEnvelopeLocked];
    if (![current isEqualToData:envelope] && ![DatabaseDigest(current ?: NSData.data) isEqualToString:pending[@"source"]]) { return DatabasePendingInvalid; }
    NSString *committed = databaseTransactionResolver == nil ? nil : databaseTransactionResolver();
    if (committed == nil) {
        self.undecidedEnvelope = envelope;
        return DatabasePendingUndecided;
    }
    if ([committed isEqualToString:pending[@"id"]]) {
        self.resolvedEnvelope = envelope;
        NSData *key = self.envelopeKeys[envelope];
        self.envelopeKeys = key == nil ? @{} : @{envelope: key};
        self.migrationEnvelope = key == nil ? nil : envelope;
        self.authorizedLegacyEnvelope = nil;
        self.authorizedLegacyPlainDigest = nil;
        if (![current isEqualToData:envelope] && !DatabaseWrite(envelope, self.path)) { return DatabasePendingResolved; }
        unlink(self.pendingPath.fileSystemRepresentation);
        return DatabasePendingResolved;
    }
    if (![current isEqualToData:envelope]) {
        NSMutableDictionary *keys = [self.envelopeKeys mutableCopy];
        [keys removeObjectForKey:envelope];
        self.envelopeKeys = keys;
    }
    return unlink(self.pendingPath.fileSystemRepresentation) == 0 ? DatabasePendingResolved : DatabasePendingAborted;
}

-(NSData *)undecidedPlainLocked {
    NSData *current = [self openEnvelopeLocked:[self currentEnvelopeLocked]];
    NSData *candidate = [self openEnvelopeLocked:self.undecidedEnvelope];
    if (current != nil && candidate != nil && ![current isEqualToData:candidate]) { return nil; }
    return current ?: candidate;
}

-(id)initWithPath:(NSString *)path {
    self = [super init];
    if (self != nil) {
        self.rootPath = path;
        [self initializeStorage];
    }
    return self;
}

-(void)initializeStorage {
    [NSFileManager.defaultManager createDirectoryAtPath:self.rootPath withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:nil];
    [self locked:^id {
        [self configureCredentialsLocked:AppEncryptionParameters.defaultKey];
        if (![self resolvePendingLocked] || DatabaseExists(self.path) || DatabaseExists(self.legacyEncryptedPath) || DatabaseExists(self.legacyPath)) { return nil; }
        NSArray *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.rootPath error:nil];
        if (entries == nil) { return nil; }
        for (NSString *entry in entries) {
            if ([entry hasPrefix:@"account-"] || [entry hasPrefix:@".tempkeyEncrypted.writing-"] || [entry hasPrefix:@".tempkeyEncrypted.v2.writing-"] || [entry hasPrefix:@".tempkeyEncrypted.guard-"]) { return nil; }
        }
        NSData *plain = DatabaseRandom(48);
        if (plain != nil) {
            NSData *key = nil;
            NSData *envelope = [self sealLocked:plain passcode:AppEncryptionParameters.defaultKey flags:0 key:&key];
            [self rememberEnvelopeLocked:envelope key:key];
            self.migrationEnvelope = envelope;
            [self prepareStorageLocked:plain];
        }
        return nil;
    } allowReadOnly:YES];
}

-(void)retryAccess {
    @synchronized (AppEncryptionParameters.class) {
        [self clearCredentialsLocked];
        [databaseDeviceKeyCreationFailures removeObjectForKey:self.rootPath];
        [self initializeStorage];
    }
}

-(BOOL)adoptCredentialsFrom:(AppEncryptionParameters *)other {
    if (other == self) { return YES; }
    @synchronized (AppEncryptionParameters.class) {
        if (![other.rootPath.stringByStandardizingPath isEqualToString:self.rootPath.stringByStandardizingPath]) { return NO; }
        self.envelopeKeys = other.envelopeKeys;
        self.legacyDigest = other.legacyDigest;
        self.authorizedLegacyEnvelope = other.authorizedLegacyEnvelope;
        self.authorizedLegacyPlainDigest = other.authorizedLegacyPlainDigest;
        self.migrationEnvelope = other.migrationEnvelope;
        self.resolvedEnvelope = nil;
        self.undecidedEnvelope = nil;
        self.usesDefaultPasscode = other.usesDefaultPasscode;
        return YES;
    }
}

-(void)applyPasscode:(NSString *)passcode {
    @synchronized (AppEncryptionParameters.class) {
        [self clearCredentialsLocked];
        [self locked:^id {
            [self configureCredentialsLocked:passcode];
            return nil;
        } allowReadOnly:YES];
    }
}

-(NSData *)plainLocked {
    DatabasePendingState state = [self resolvePendingStateLocked];
    if (state == DatabasePendingInvalid) { return nil; }
    if (state == DatabasePendingUndecided) { return [self undecidedPlainLocked]; }
    if (self.resolvedEnvelope != nil) { return [self openEnvelopeLocked:self.resolvedEnvelope]; }
    if (DatabaseExists(self.path)) { return [self openEnvelopeLocked:DatabaseRead(self.path)]; }
    if (DatabaseExists(self.legacyEncryptedPath)) { return [self openEnvelopeLocked:DatabaseRead(self.legacyEncryptedPath)]; }
    NSData *legacy = DatabaseRead(self.legacyPath);
    return self.usesDefaultPasscode && legacy.length == 48 && [DatabaseDigest(legacy) isEqualToString:self.authorizedLegacyPlainDigest] ? legacy : nil;
}

-(DeviceSpecificEncryptionParameters *)decrypt {
    return [self locked:^id {
        NSData *plain = [self plainLocked];
        if (plain == nil) { return nil; }
        [self prepareStorageLocked:plain];
        return DatabaseParameters(plain);
    } allowReadOnly:YES];
}

-(NSArray<NSData *> *)statusCandidatesLocked:(DatabasePendingState)state {
    if (state == DatabasePendingUndecided) {
        NSData *current = [self currentEnvelopeLocked];
        return current == nil ? @[self.undecidedEnvelope] : @[current, self.undecidedEnvelope];
    }
    if (self.resolvedEnvelope != nil) { return @[self.resolvedEnvelope]; }
    if (DatabaseExists(self.path)) { return @[DatabaseRead(self.path) ?: NSData.data]; }
    if (DatabaseExists(self.legacyEncryptedPath)) { return @[DatabaseRead(self.legacyEncryptedPath) ?: NSData.data]; }
    return @[];
}

-(AppEncryptionStatus)status {
    NSNumber *result = [self locked:^id {
        DatabasePendingState state = [self resolvePendingStateLocked];
        if (state == DatabasePendingInvalid) { return @(AppEncryptionStatusDamaged); }
        NSArray<NSData *> *candidates = [self statusCandidatesLocked:state];
        NSData *opened = nil;
        for (NSData *envelope in candidates) {
            NSData *plain = [self openEnvelopeLocked:envelope];
            if (plain == nil) { continue; }
            if (opened != nil && ![opened isEqualToData:plain]) { return @(AppEncryptionStatusDamaged); }
            opened = plain;
        }
        if (opened != nil) { return @(AppEncryptionStatusOk); }
        if (candidates.count == 0) {
            NSData *legacy = DatabaseRead(self.legacyPath);
            if (legacy.length != 48) { return @(AppEncryptionStatusDamaged); }
            return @(self.usesDefaultPasscode && [DatabaseDigest(legacy) isEqualToString:self.authorizedLegacyPlainDigest] ? AppEncryptionStatusOk : AppEncryptionStatusWrongPasscode);
        }
        BOOL passcodeRequired = NO;
        BOOL readable = NO;
        for (NSData *envelope in candidates) {
            if (DatabaseDeviceBoundEnvelope(envelope)) {
                DatabaseDeviceKey *device = [self deviceKeyLocked:NO];
                switch (DatabaseDeviceKeyFailure(device)) {
                    case DatabaseDeviceKeyStatusMissing:
                        return @(AppEncryptionStatusDeviceKeyMissing);
                    case DatabaseDeviceKeyStatusDamaged:
                        return @(AppEncryptionStatusDeviceKeyDamaged);
                    case DatabaseDeviceKeyStatusUnavailable:
                        return @(AppEncryptionStatusDeviceKeyUnavailable);
                    case DatabaseDeviceKeyStatusAvailable:
                        break;
                }
                if (!DatabaseDeviceKeyMatches(envelope, device.key)) { return @(AppEncryptionStatusDeviceKeyMismatch); }
                if (DatabaseEnvelopeProtected(envelope)) {
                    passcodeRequired = YES;
                } else if (DatabaseOpenWithKey(envelope, DatabaseDeviceBoundKey(device.key, nil)) != nil) {
                    readable = YES;
                }
            } else if (DatabaseEnvelopeProtected(envelope) || envelope.length == 64) {
                passcodeRequired = YES;
            } else if (DatabasePasscodeEnvelope(envelope) && DatabaseDefaultEnvelopeKey(envelope) != nil) {
                readable = YES;
            }
        }
        if (readable && state != DatabasePendingUndecided) { return @(AppEncryptionStatusOk); }
        if (!passcodeRequired && !readable) { return @(AppEncryptionStatusDamaged); }
        return @(state == DatabasePendingUndecided ? AppEncryptionStatusRecoveryPending : AppEncryptionStatusWrongPasscode);
    } allowReadOnly:YES];
    return result == nil ? AppEncryptionStatusDatabaseUnavailable : (AppEncryptionStatus)result.integerValue;
}

-(BOOL)rotationRequested {
    return [[self locked:^id {
        NSData *plain = [self plainLocked];
        if (plain == nil) { return @NO; }
        for (NSData *envelope in @[self.resolvedEnvelope ?: NSData.data, [self currentEnvelopeLocked] ?: NSData.data, self.undecidedEnvelope ?: NSData.data]) {
            if (DatabaseEnvelopeRotationRequested(envelope) && [[self openEnvelopeLocked:envelope] isEqualToData:plain]) { return @YES; }
        }
        return @NO;
    } allowReadOnly:YES] boolValue];
}

-(BOOL)resealLocked:(NSData *(^)(NSData *plain))payload flags:(uint8_t (^)(uint8_t flags))flags {
    if (!databaseDeviceKeyOwner) { return NO; }
    NSData *plain = [self plainLocked];
    if (plain == nil || DatabaseExists(self.pendingPath) || ![self prepareStorageLocked:plain]) { return NO; }
    NSData *current = DatabaseRead(self.path);
    NSData *key = self.envelopeKeys[current];
    if (!DatabaseDeviceBoundEnvelope(current) || ![DatabaseOpenWithKey(current, key) isEqualToData:plain]) { return NO; }
    NSData *updated = payload(plain);
    if (updated == nil) { return NO; }
    NSData *envelope = DatabaseSealDeviceBound(updated, flags(((const uint8_t *)current.bytes)[12]), DatabaseEnvelopeRounds(current), DatabaseEnvelopeDeviceKeyCheck(current), DatabaseEnvelopeSalt(current), key);
    if (envelope == nil || !DatabaseWrite(envelope, self.path)) { return NO; }
    [self rememberEnvelopeLocked:envelope key:key];
    self.migrationEnvelope = envelope;
    return [[self openEnvelopeLocked:DatabaseRead(self.path)] isEqualToData:updated];
}

-(BOOL)beginRotation {
    return [[self locked:^id {
        return @([self resealLocked:^NSData *(NSData *plain) {
            NSData *fresh = DatabaseRandom(48);
            if (plain.length != 48 || fresh == nil) { return nil; }
            NSMutableData *payload = [fresh mutableCopy];
            [payload appendData:plain];
            return payload;
        } flags:^uint8_t(uint8_t flags) {
            return flags & databaseFlagProtected;
        }]);
    }] boolValue];
}

-(BOOL)finishRotation {
    return [[self locked:^id {
        return @([self resealLocked:^NSData *(NSData *plain) {
            return plain.length == 96 ? [plain subdataWithRange:NSMakeRange(0, 48)] : nil;
        } flags:^uint8_t(uint8_t flags) {
            return flags;
        }]);
    }] boolValue];
}

-(BOOL)change:(NSString *)passcode {
    return [[self locked:^id {
        NSData *plain = [self plainLocked];
        if (plain == nil || DatabaseExists(self.pendingPath) || ![self prepareStorageLocked:plain]) { return @NO; }
        NSData *key = nil;
        NSData *envelope = [self sealLocked:plain passcode:passcode flags:DatabaseEnvelopeRotationRequested(DatabaseRead(self.path)) ? databaseFlagRotationRequested : 0 key:&key];
        if (!DatabaseWrite(envelope, self.path)) { return @NO; }
        [self adoptEnvelopeLocked:envelope key:key passcode:passcode];
        if ([DatabaseRead(self.legacyPath) isEqualToData:plain]) { unlink(self.legacyPath.fileSystemRepresentation); }
        return @YES;
    }] boolValue];
}

-(BOOL)remove { return [self change:AppEncryptionParameters.defaultKey]; }

-(BOOL)change:(NSString *)passcode credentialUpdate:(BOOL (^)(NSString *))credentialUpdate {
    return [self change:passcode requestingRotation:NO credentialUpdate:credentialUpdate];
}

-(BOOL)change:(NSString *)passcode requestingRotation:(BOOL)requestRotation credentialUpdate:(BOOL (^)(NSString *))credentialUpdate {
    return [[self locked:^id {
        NSData *plain = [self plainLocked];
        if (plain == nil || DatabaseExists(self.pendingPath) || databaseTransactionResolver == nil || ![self prepareStorageLocked:plain]) { return nil; }
        NSData *source = DatabaseRead(self.path);
        if (source == nil) { return nil; }
        NSData *key = nil;
        NSData *envelope = [self sealLocked:plain passcode:passcode flags:requestRotation || DatabaseEnvelopeRotationRequested(source) ? databaseFlagRotationRequested : 0 key:&key];
        if (envelope == nil) { return nil; }
        NSString *identifier = [NSUUID.UUID.UUIDString stringByAppendingFormat:@":%@", DatabaseDigest(envelope)];
        NSData *pending = [NSPropertyListSerialization dataWithPropertyList:@{@"id": identifier, @"envelope": envelope, @"source": DatabaseDigest(source)} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (!DatabaseWrite(pending, self.pendingPath)) { return @NO; }
        [self rememberEnvelopeLocked:envelope key:key];
        credentialUpdate(identifier);
        NSString *committed = databaseTransactionResolver();
        if (committed == nil) { return @NO; }
        BOOL success = [committed isEqualToString:identifier];
        [self resolvePendingLocked];
        if (success) { [self adoptEnvelopeLocked:envelope key:key passcode:passcode]; }
        return @(success);
    }] boolValue];
}

-(BOOL)hasPendingChange {
    return DatabaseExists(self.pendingPath);
}

-(BOOL)resolvePendingChange {
    return [[self locked:^id { return @([self resolvePendingLocked]); }] boolValue];
}

-(BOOL)hasPasscode {
    NSNumber *result = [self locked:^id {
        DatabasePendingState state = [self resolvePendingStateLocked];
        if (state == DatabasePendingInvalid || state == DatabasePendingUndecided) { return @YES; }
        NSData *current = self.resolvedEnvelope ?: [self currentEnvelopeLocked];
        if (DatabaseEnvelopeProtected(current)) { return @YES; }
        if (DatabasePasscodeEnvelope(current)) { return @(DatabaseDefaultEnvelopeKey(current) == nil); }
        if (DatabaseDeviceBoundEnvelope(current)) {
            if (self.usesDefaultPasscode) { return @([self openEnvelopeLocked:current] == nil); }
            if (DatabaseOpenWithKey(current, self.envelopeKeys[current]) != nil) { return @NO; }
            DatabaseDeviceKey *device = [self deviceKeyLocked:NO];
            return @(!DatabaseDeviceKeyAvailable(device) || DatabaseOpenWithKey(current, DatabaseDeviceBoundKey(device.key, nil)) == nil);
        }
        if (current != nil) { return @(DatabaseOpen(current, AppEncryptionParameters.defaultKey) == nil); }
        if (DatabaseExists(self.path) || DatabaseExists(self.legacyEncryptedPath)) { return @YES; }
        return @(DatabaseRead(self.legacyPath).length != 48);
    } allowReadOnly:YES];
    return result == nil || result.boolValue;
}

-(AppPasscodeState)passcodeState {
    AppPasscodeState state;
    if (DatabaseExists(self.path)) {
        state = DatabaseEnvelopePasscodeState(DatabaseRead(self.path));
    } else if (DatabaseExists(self.legacyEncryptedPath)) {
        state = DatabaseEnvelopePasscodeState(DatabaseRead(self.legacyEncryptedPath));
    } else if (DatabaseExists(self.legacyPath)) {
        state = DatabaseRead(self.legacyPath).length == 48 ? AppPasscodeStateNotSet : AppPasscodeStateUnknown;
    } else {
        state = AppPasscodeStateNotSet;
    }
    if (state == AppPasscodeStateSet || !DatabaseExists(self.pendingPath)) { return state; }
    NSData *data = DatabaseRead(self.pendingPath);
    id pending = data == nil ? nil : [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil];
    if (![pending isKindOfClass:NSDictionary.class] || ![pending[@"envelope"] isKindOfClass:NSData.class]) { return state; }
    return DatabaseEnvelopePasscodeState(pending[@"envelope"]) == AppPasscodeStateSet ? AppPasscodeStateSet : state;
}

@end
