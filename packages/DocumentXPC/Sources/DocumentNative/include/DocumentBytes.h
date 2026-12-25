#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>

CF_ASSUME_NONNULL_BEGIN

int32_t document_pixel_buffer_byte(CVPixelBufferRef buffer, size_t row, size_t column);
bool document_extension_is_image(CFStringRef extension);

CF_ASSUME_NONNULL_END
