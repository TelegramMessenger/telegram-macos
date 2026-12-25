#ifndef TELEGRAM_ZIP_DEFLATE_H
#define TELEGRAM_ZIP_DEFLATE_H

#include <stddef.h>
#include <stdint.h>

typedef struct telegram_zip_deflater telegram_zip_deflater;

typedef enum {
    telegram_zip_deflate_failed,
    telegram_zip_deflate_more,
    telegram_zip_deflate_finished,
} telegram_zip_deflate_result;

telegram_zip_deflater *telegram_zip_deflater_create(void);
void telegram_zip_deflater_free(telegram_zip_deflater *deflater);
telegram_zip_deflate_result telegram_zip_deflater_run(telegram_zip_deflater *deflater, const uint8_t *input, size_t input_size, size_t *consumed, uint8_t *output, size_t output_capacity, size_t *written, int finish);
uint32_t telegram_zip_deflater_crc(const telegram_zip_deflater *deflater);
int telegram_zip_deflater_is_text(const telegram_zip_deflater *deflater);

#endif
