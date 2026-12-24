#import "Mozjpeg.h"
#import "turbojpeg.h"
#import "jpeglib.h"
#import <AppKit/AppKit.h>

NSData * _Nullable compressJPEGData(CGImageRef _Nonnull sourceImage, int quality) {
    size_t imageWidth = CGImageGetWidth(sourceImage);
    size_t imageHeight = CGImageGetHeight(sourceImage);
    if (imageWidth == 0 || imageHeight == 0 || imageWidth > JPEG_MAX_DIMENSION || imageHeight > JPEG_MAX_DIMENSION) {
        return nil;
    }
    int width = (int)imageWidth;
    int height = (int)imageHeight;
    
    int targetBytesPerRow = ((4 * (int)width) + 15) & (~15);
    size_t targetLength = (size_t)targetBytesPerRow * (size_t)height;
    if (targetLength > INT_MAX) {
        return nil;
    }
    uint8_t *targetMemory = malloc(targetLength);
    if (targetMemory == NULL) {
        return nil;
    }
    
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo bitmapInfo = kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Host;
    
    CGContextRef targetContext = CGBitmapContextCreate(targetMemory, width, height, 8, targetBytesPerRow, colorSpace, bitmapInfo);
    
    
    CGColorSpaceRelease(colorSpace);
    
    CGContextSetFillColorWithColor(targetContext, [NSColor whiteColor].CGColor);
    CGContextFillRect(targetContext, CGRectMake(0, 0, width, height));
    
    CGContextDrawImage(targetContext, CGRectMake(0, 0, width, height), sourceImage);
    
    
    CGContextRelease(targetContext);
    
    struct jpeg_compress_struct cinfo;
    struct jpeg_error_mgr jerr;
    cinfo.err = jpeg_std_error(&jerr);
    jpeg_create_compress(&cinfo);
    
    uint8_t *outBuffer = NULL;
    unsigned long outSize = 0;
    jpeg_mem_dest(&cinfo, &outBuffer, &outSize);
    
    cinfo.image_width = (uint32_t)width;
    cinfo.image_height = (uint32_t)height;
    cinfo.input_components = 4;
    cinfo.in_color_space = JCS_EXT_BGRX;
    jpeg_c_set_int_param(&cinfo, JINT_COMPRESS_PROFILE, JCP_FASTEST);
    jpeg_set_defaults(&cinfo);
    cinfo.arith_code = FALSE;
    cinfo.dct_method = JDCT_ISLOW;
    cinfo.optimize_coding = TRUE;
    jpeg_set_quality(&cinfo, quality, 1);
    jpeg_simple_progression(&cinfo);
    jpeg_start_compress(&cinfo, 1);
    
    JSAMPROW rowPointer[1];
    while (cinfo.next_scanline < cinfo.image_height) {
        rowPointer[0] = (JSAMPROW)(targetMemory + cinfo.next_scanline * targetBytesPerRow);
        jpeg_write_scanlines(&cinfo, rowPointer, 1);
    }
    
    jpeg_finish_compress(&cinfo);
    
    NSData *result = [[NSData alloc] initWithBytes:outBuffer length:outSize];
    
    jpeg_destroy_compress(&cinfo);
    
    free(outBuffer);
    free(targetMemory);
    
    return result;
}
