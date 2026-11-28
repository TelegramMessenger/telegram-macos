#import <Foundation/Foundation.h>
#import <Security/Security.h>

@interface DeviceSpecificEncryptionParameters : NSObject

@property (nonatomic, strong) NSData * _Nonnull key;
@property (nonatomic, strong) NSData * _Nonnull salt;
@property (nonatomic, strong) NSData * _Nullable previousKey;
@property (nonatomic, strong) NSData * _Nullable previousSalt;

@end

typedef NS_ENUM(NSInteger, DatabaseDeviceKeyStatus) {
    DatabaseDeviceKeyStatusAvailable = 0,
    DatabaseDeviceKeyStatusMissing = 1,
    DatabaseDeviceKeyStatusUnavailable = 2,
    DatabaseDeviceKeyStatusDamaged = 3
};

@interface DatabaseDeviceKey : NSObject

@property (nonatomic, readonly) DatabaseDeviceKeyStatus status;
@property (nonatomic, strong, readonly) NSData * _Nullable key;

+(DatabaseDeviceKey * _Nonnull)availableKey:(NSData * _Nonnull)key NS_SWIFT_NAME(available(_:));
+(DatabaseDeviceKey * _Nonnull)missingKey NS_SWIFT_NAME(missing());
+(DatabaseDeviceKey * _Nonnull)unavailableKey NS_SWIFT_NAME(unavailable());
+(DatabaseDeviceKey * _Nonnull)damagedKey NS_SWIFT_NAME(damaged());

@end

typedef NS_ENUM(NSInteger, AppPasscodeState) {
    AppPasscodeStateNotSet = 0,
    AppPasscodeStateSet = 1,
    AppPasscodeStateUnknown = 2
};

typedef NS_ENUM(NSInteger, AppEncryptionStatus) {
    AppEncryptionStatusOk = 0,
    AppEncryptionStatusWrongPasscode = 1,
    AppEncryptionStatusDeviceKeyUnavailable = 2,
    AppEncryptionStatusDeviceKeyMissing = 3,
    AppEncryptionStatusRecoveryPending = 4,
    AppEncryptionStatusDamaged = 5,
    AppEncryptionStatusDeviceKeyMismatch = 6,
    AppEncryptionStatusDeviceKeyDamaged = 7,
    AppEncryptionStatusDatabaseUnavailable = 8
};


@interface AppEncryptionParameters : NSObject

-(id _Nonnull)initWithPath:(NSString * _Nonnull)path;
-(void)retryAccess;
-(void)applyPasscode:(NSString * _Nonnull)passcode;
-(BOOL)adoptCredentialsFrom:(AppEncryptionParameters * _Nonnull)other;
+(NSUInteger)keyDerivationCount;
-(BOOL)change:(NSString * _Nonnull)passcode;
-(BOOL)remove;
+(void)setTransactionResolver:(NSString * _Nullable (^ _Nonnull)(void))resolver;
+(void)setDeviceKeyProvider:(DatabaseDeviceKey * _Nonnull (^ _Nullable)(NSString * _Nonnull rootPath, BOOL create))provider owner:(BOOL)owner;
+(DeviceSpecificEncryptionParameters * _Nullable)accountsMetadataEncryptionWithPath:(NSString * _Nonnull)path status:(DatabaseDeviceKeyStatus * _Nullable)status;
-(BOOL)change:(NSString * _Nonnull)passcode credentialUpdate:(BOOL (^ _Nonnull)(NSString * _Nonnull))credentialUpdate;
-(BOOL)change:(NSString * _Nonnull)passcode requestingRotation:(BOOL)requestRotation credentialUpdate:(BOOL (^ _Nonnull)(NSString * _Nonnull))credentialUpdate;
-(BOOL)beginRotation;
-(BOOL)finishRotation;
-(BOOL)rotationRequested;
-(AppEncryptionStatus)status;
-(BOOL)resolvePendingChange;
-(BOOL)hasPendingChange;
+(NSString * _Nonnull)defaultKey;
-(DeviceSpecificEncryptionParameters * _Nullable)decrypt;

-(BOOL)hasPasscode;
-(AppPasscodeState)passcodeState;
@end

@interface LocalPrivateKey : NSObject {
    SecKeyRef _privateKey;
    SecKeyRef _publicKey;
}
- (NSData * _Nullable)encrypt:(NSData * _Nonnull)data;
- (NSData * _Nullable)decrypt:(NSData * _Nonnull)data cancelled:(bool *)cancelled;

@end

@interface BuildConfig : NSObject

+ (DeviceSpecificEncryptionParameters * _Nonnull)deviceSpecificEncryptionParameters:(NSString * _Nonnull)rootPath baseAppBundleId:(NSString * _Nonnull)baseAppBundleId;

+ (LocalPrivateKey * _Nullable)createApplicationSecretKey;

@end
