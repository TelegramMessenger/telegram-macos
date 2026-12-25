#pragma once
#include <stdint.h>

typedef struct platform_windows_text_page platform_windows_text_page;

typedef struct {
    int32_t line;
    float x;
    float y;
    float width;
    float height;
} platform_windows_text_place;

int32_t platform_windows_text_language(int32_t index, uint16_t *units, int32_t capacity);
int32_t platform_windows_text_maximum_side(void);

platform_windows_text_page *platform_windows_text_read(const uint16_t *language, int32_t language_length, const uint8_t *gray, int64_t count, int32_t width, int32_t height);
double platform_windows_text_angle(const platform_windows_text_page *page);
int32_t platform_windows_text_word_count(const platform_windows_text_page *page);
int32_t platform_windows_text_word(const platform_windows_text_page *page, int32_t index, platform_windows_text_place *place, uint16_t *units, int32_t capacity);
void platform_windows_text_close(platform_windows_text_page *page);
