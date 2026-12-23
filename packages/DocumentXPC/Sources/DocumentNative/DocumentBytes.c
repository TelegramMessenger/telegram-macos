#include "DocumentBytes.h"
#include <CoreServices/CoreServices.h>
#include <sqlite3.h>

bool document_digest_data(CC_SHA256_CTX *digest, CFDataRef data) {
    CFIndex length = CFDataGetLength(data);
    if (length < 0 || (uint64_t)length > UINT32_MAX) {
        return false;
    }
    if (length > 0) {
        const uint8_t *bytes = CFDataGetBytePtr(data);
        if (bytes == NULL) {
            return false;
        }
        CC_SHA256_Update(digest, bytes, (CC_LONG)length);
    }
    return true;
}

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

int document_sqlite_bind_data(sqlite3_stmt *statement, int index, CFDataRef data) {
    CFIndex length = CFDataGetLength(data);
    if (length < 0 || length > INT32_MAX) {
        return SQLITE_TOOBIG;
    }
    return sqlite3_bind_blob(statement, index, CFDataGetBytePtr(data), (int)length, SQLITE_TRANSIENT);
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
