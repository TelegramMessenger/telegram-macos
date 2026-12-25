#include "DocumentBytes.h"
#include <CoreServices/CoreServices.h>

int32_t document_pixel_buffer_byte(CVPixelBufferRef buffer, size_t row, size_t column) {
    if (CVPixelBufferIsPlanar(buffer) || CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
        return -1;
    }
    int32_t value = -1;
    const uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
    size_t bytesPerRow = CVPixelBufferGetBytesPerRow(buffer);
    if (base != NULL && row < CVPixelBufferGetHeight(buffer) && column < bytesPerRow) {
        value = base[row * bytesPerRow + column];
    }
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    return value;
}

bool document_extension_is_image(CFStringRef extension) {
    CFStringRef type = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, extension, NULL);
    if (type == NULL) {
        return false;
    }
    bool image = UTTypeConformsTo(type, kUTTypeImage);
    CFRelease(type);
    return image;
}
