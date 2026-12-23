#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif
    
NSString *recognizeMRZ(CGImageRef input, CGRect *boundingRect, NSData *model);

#ifdef __cplusplus
}
#endif
