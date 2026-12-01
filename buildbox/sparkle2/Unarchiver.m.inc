#import "SUSignatures.h"
#import "SUUnarchiverProtocol.h"

extern char *TGExtractUpdate(const char *, const char *, const char *, const char *);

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
        char *failure = TGExtractUpdate(self.archive.fileSystemRepresentation, self.destination.fileSystemRepresentation, self.host.fileSystemRepresentation, self.signature.UTF8String);
        NSError *error = failure == NULL ? nil : [NSError errorWithDomain:SUSparkleErrorDomain code:SUUnarchivingError userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithUTF8String:failure]}];
        free(failure);
        dispatch_async(dispatch_get_main_queue(), ^{ completionBlock(error); });
    });
}
@end
