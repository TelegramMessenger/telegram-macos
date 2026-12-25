#ifndef TELEGRAM_ZLIB_SHIM_H
#define TELEGRAM_ZLIB_SHIM_H

#include <stddef.h>
#include <stdint.h>
#include <zlib.h>

int telegram_zlib_deflate(const uint8_t *input, size_t input_size, uint8_t *output, size_t output_capacity, int window, int level, int strategy, size_t *written);
int telegram_zlib_inflate(const uint8_t *input, size_t input_size, uint8_t *output, size_t output_capacity, int window, size_t *written);
int telegram_zlib_inflate_bounded(const uint8_t *input, size_t input_size, int window, size_t maximum_output_size, uint8_t **output, size_t *written);

#endif
