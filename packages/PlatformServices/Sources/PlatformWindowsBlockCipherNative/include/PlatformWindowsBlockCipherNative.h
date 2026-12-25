#ifndef PLATFORM_WINDOWS_BLOCK_CIPHER_NATIVE_H
#define PLATFORM_WINDOWS_BLOCK_CIPHER_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int32_t platform_windows_block_cipher_encrypt(
    const uint8_t *input,
    size_t input_length,
    const uint8_t *key,
    size_t key_length,
    const uint8_t *iv,
    size_t iv_length,
    uint8_t *output,
    size_t output_capacity,
    size_t *written_out
);

int32_t platform_windows_block_cipher_decrypt(
    const uint8_t *input,
    size_t input_length,
    const uint8_t *key,
    size_t key_length,
    const uint8_t *iv,
    size_t iv_length,
    uint8_t *output,
    size_t output_capacity,
    size_t *written_out
);

#ifdef __cplusplus
}
#endif

#endif
