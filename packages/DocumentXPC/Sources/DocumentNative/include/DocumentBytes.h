#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <CommonCrypto/CommonDigest.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>

typedef struct sqlite3_stmt sqlite3_stmt;

CF_ASSUME_NONNULL_BEGIN

bool document_bitmap_ready(CGContextRef bitmap);
bool document_bitmap_fill(CGContextRef bitmap, uint8_t value);
bool document_bitmap_clear_padding(CGContextRef bitmap, size_t activeBytes);
bool document_bitmap_copy_rows(CGContextRef bitmap, CFDataRef source, size_t sourceRow, size_t rowBytes, size_t rows);
bool document_bitmap_read(CGContextRef bitmap, size_t offset, uint8_t *target, size_t count);
bool document_digest_bitmap(CC_SHA256_CTX *digest, CGContextRef bitmap, size_t count);
bool document_digest_data(CC_SHA256_CTX *digest, CFDataRef data);
int32_t document_pixel_buffer_byte(CVPixelBufferRef buffer, size_t row, size_t column);
int document_sqlite_bind_data(sqlite3_stmt *statement, int index, CFDataRef data);
bool document_extension_is_image(CFStringRef extension);

CF_ASSUME_NONNULL_END
