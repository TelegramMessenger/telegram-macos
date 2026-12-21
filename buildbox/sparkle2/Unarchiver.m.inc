#import "SUSignatures.h"
#import "SUUnarchiverProtocol.h"

@interface TGUpdateUnarchiver : NSObject <SUUnarchiverProtocol>
@property(nonatomic, copy) NSString *archive;
@property(nonatomic, copy) NSString *destination;
@property(nonatomic, copy) NSString *host;
@property(nonatomic, copy) NSString *signature;
@end

@implementation TGUpdateUnarchiver
+ (BOOL)mustValidateBeforeExtraction { return YES; }
- (BOOL)needsVerifyBeforeExtractionKey { return NO; }
- (void)unarchiveWithCompletionBlock:(void (^)(NSError *))completionBlock progressBlock:(void (^)(double))progressBlock waitForCleanup:(BOOL)waitForCleanup {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *failure = [TelegramUpdateExtraction extractArchive:self.archive into:self.destination host:self.host signature:self.signature];
        NSError *error = failure == nil ? nil : [NSError errorWithDomain:SUSparkleErrorDomain code:SUUnarchivingError userInfo:@{NSLocalizedDescriptionKey: failure}];
        dispatch_async(dispatch_get_main_queue(), ^{ completionBlock(error); });
    });
}
@end
