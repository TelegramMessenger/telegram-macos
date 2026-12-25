#ifndef CrashMarkerText_h
#define CrashMarkerText_h

#include <stddef.h>

static size_t appendCrashNumber(char *buffer, size_t offset, long long value) {
    char digits[24];
    size_t count = 0;
    if (value < 0) {
        value = 0;
    }
    do {
        digits[count++] = (char)('0' + value % 10);
        value /= 10;
    } while (value > 0 && count < sizeof(digits));
    while (count > 0) {
        buffer[offset++] = digits[--count];
    }
    return offset;
}

static size_t appendCrashText(char *buffer, size_t offset, size_t limit, const char *text) {
    for (size_t i = 0; text[i] != 0 && offset < limit; i++) {
        unsigned char character = (unsigned char)text[i];
        buffer[offset++] = (character < 0x20 || character > 0x7e) ? '?' : (char)character;
    }
    return offset;
}

static size_t appendCrashLine(char *buffer, size_t offset, size_t capacity, const char *key, const char *value) {
    offset = appendCrashText(buffer, offset, capacity - 1, key);
    offset = appendCrashText(buffer, offset, capacity - 1, value);
    if (offset < capacity) {
        buffer[offset++] = '\n';
    }
    return offset;
}

#endif
