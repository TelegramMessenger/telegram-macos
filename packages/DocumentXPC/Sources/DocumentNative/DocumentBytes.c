#include "DocumentBytes.h"
#include <CoreServices/CoreServices.h>
#include <sqlite3.h>
#include <string.h>

static uint8_t *document_bitmap_bytes(CGContextRef bitmap, size_t *length) {
    uint8_t *bytes = CGBitmapContextGetData(bitmap);
    if (bytes == NULL || __builtin_mul_overflow(CGBitmapContextGetBytesPerRow(bitmap), CGBitmapContextGetHeight(bitmap), length)) {
        return NULL;
    }
    return bytes;
}

bool document_bitmap_ready(CGContextRef bitmap) {
    size_t length;
    return document_bitmap_bytes(bitmap, &length) != NULL;
}

bool document_bitmap_fill(CGContextRef bitmap, uint8_t value) {
    size_t length;
    uint8_t *bytes = document_bitmap_bytes(bitmap, &length);
    if (bytes == NULL) {
        return false;
    }
    memset(bytes, value, length);
    return true;
}

bool document_bitmap_clear_padding(CGContextRef bitmap, size_t activeBytes) {
    size_t length;
    uint8_t *bytes = document_bitmap_bytes(bitmap, &length);
    if (bytes == NULL) {
        return false;
    }
    size_t row = CGBitmapContextGetBytesPerRow(bitmap), height = CGBitmapContextGetHeight(bitmap);
    if (activeBytes >= row) {
        return true;
    }
    for (size_t y = 0; y < height; y++) {
        memset(bytes + y * row + activeBytes, 0, row - activeBytes);
    }
    return true;
}

bool document_bitmap_copy_rows(CGContextRef bitmap, CFDataRef source, size_t sourceRow, size_t rowBytes, size_t rows) {
    size_t length, leading, needed;
    uint8_t *target = document_bitmap_bytes(bitmap, &length);
    CFIndex sourceLength = CFDataGetLength(source);
    size_t targetRow = CGBitmapContextGetBytesPerRow(bitmap);
    if (target == NULL || rows == 0 || rowBytes == 0 || sourceLength < 0 || sourceRow < rowBytes || rowBytes > targetRow || rows > CGBitmapContextGetHeight(bitmap)) {
        return false;
    }
    if (__builtin_mul_overflow(sourceRow, rows - 1, &leading) || __builtin_add_overflow(leading, rowBytes, &needed) || needed > (size_t)sourceLength) {
        return false;
    }
    const uint8_t *bytes = CFDataGetBytePtr(source);
    if (bytes == NULL) {
        return false;
    }
    for (size_t y = 0; y < rows; y++) {
        memcpy(target + y * targetRow, bytes + y * sourceRow, rowBytes);
    }
    return true;
}

bool document_bitmap_read(CGContextRef bitmap, size_t offset, uint8_t *target, size_t count) {
    size_t length;
    uint8_t *bytes = document_bitmap_bytes(bitmap, &length);
    if (bytes == NULL || target == NULL || offset > length || count > length - offset) {
        return false;
    }
    memcpy(target, bytes + offset, count);
    return true;
}

bool document_digest_bitmap(CC_SHA256_CTX *digest, CGContextRef bitmap, size_t count) {
    size_t length;
    uint8_t *bytes = document_bitmap_bytes(bitmap, &length);
    if (bytes == NULL || count > length || count > UINT32_MAX) {
        return false;
    }
    CC_SHA256_Update(digest, bytes, (CC_LONG)count);
    return true;
}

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
