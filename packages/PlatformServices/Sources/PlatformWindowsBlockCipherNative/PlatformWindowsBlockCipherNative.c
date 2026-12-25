#include "PlatformWindowsBlockCipherNative.h"

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

static int32_t platform_windows_block_cipher_crypt(
    int is_encrypt,
    const uint8_t *input,
    size_t input_length,
    const uint8_t *key,
    size_t key_length,
    const uint8_t *iv,
    size_t iv_length,
    uint8_t *output,
    size_t output_capacity,
    size_t *written_out
) {
    if (!key || key_length != 32u || !iv || iv_length != 16u || !output || !written_out) {
        return 0;
    }
    *written_out = 0u;
    if (input_length > 0u && !input) {
        return 0;
    }

    size_t required_capacity = 0u;
    if (is_encrypt) {
        if (input_length > (size_t)ULONG_MAX - 16u) {
            return 0;
        }
        required_capacity = input_length + (16u - (input_length % 16u));
        if (output_capacity < required_capacity) {
            return 0;
        }
    } else {
        if (input_length == 0u || (input_length % 16u) != 0u || input_length > (size_t)ULONG_MAX) {
            return 0;
        }
        required_capacity = input_length;
        if (output_capacity < required_capacity) {
            return 0;
        }
    }

    BCRYPT_ALG_HANDLE alg = NULL;
    BCRYPT_KEY_HANDLE key_handle = NULL;
    PUCHAR key_object = NULL;
    ULONG key_object_length = 0u;
    ULONG property_length = 0u;
    ULONG written = 0u;
    uint8_t key_copy[32];
    uint8_t iv_copy[16];
    uint8_t empty_input = 0u;
    int32_t ok = 0;

    memcpy(key_copy, key, 32u);
    memcpy(iv_copy, iv, 16u);

    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_AES_ALGORITHM, NULL, 0u) != 0) {
        goto cleanup;
    }
    if (BCryptSetProperty(
            alg,
            BCRYPT_CHAINING_MODE,
            (PUCHAR)BCRYPT_CHAIN_MODE_CBC,
            (ULONG)sizeof(BCRYPT_CHAIN_MODE_CBC),
            0u
        ) != 0) {
        goto cleanup;
    }
    if (BCryptGetProperty(
            alg,
            BCRYPT_OBJECT_LENGTH,
            (PUCHAR)&key_object_length,
            (ULONG)sizeof(key_object_length),
            &property_length,
            0u
        ) != 0 || key_object_length == 0u) {
        goto cleanup;
    }
    key_object = (PUCHAR)malloc((size_t)key_object_length);
    if (!key_object) {
        goto cleanup;
    }
    if (BCryptGenerateSymmetricKey(
            alg,
            &key_handle,
            key_object,
            key_object_length,
            key_copy,
            32u,
            0u
        ) != 0) {
        goto cleanup;
    }

    PUCHAR input_buffer = input_length > 0u ? (PUCHAR)input : &empty_input;
    ULONG cb_output = output_capacity > (size_t)ULONG_MAX ? ULONG_MAX : (ULONG)output_capacity;
    NTSTATUS status;
    if (is_encrypt) {
        status = BCryptEncrypt(
            key_handle,
            input_buffer,
            (ULONG)input_length,
            NULL,
            iv_copy,
            16u,
            output,
            cb_output,
            &written,
            BCRYPT_BLOCK_PADDING
        );
    } else {
        status = BCryptDecrypt(
            key_handle,
            input_buffer,
            (ULONG)input_length,
            NULL,
            iv_copy,
            16u,
            output,
            cb_output,
            &written,
            BCRYPT_BLOCK_PADDING
        );
    }

    if (status == 0 && (size_t)written <= output_capacity && (is_encrypt || (size_t)written < input_length)) {
        *written_out = (size_t)written;
        ok = 1;
    } else if (!is_encrypt) {
        SecureZeroMemory(output, input_length);
    }

cleanup:
    SecureZeroMemory(key_copy, sizeof(key_copy));
    SecureZeroMemory(iv_copy, sizeof(iv_copy));
    if (key_handle) {
        BCryptDestroyKey(key_handle);
    }
    if (key_object) {
        SecureZeroMemory(key_object, (size_t)key_object_length);
        free(key_object);
    }
    if (alg) {
        BCryptCloseAlgorithmProvider(alg, 0u);
    }
    return ok;
}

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
) {
    return platform_windows_block_cipher_crypt(
        1,
        input,
        input_length,
        key,
        key_length,
        iv,
        iv_length,
        output,
        output_capacity,
        written_out
    );
}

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
) {
    return platform_windows_block_cipher_crypt(
        0,
        input,
        input_length,
        key,
        key_length,
        iv,
        iv_length,
        output,
        output_capacity,
        written_out
    );
}

#else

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
) {
    (void)input;
    (void)input_length;
    (void)key;
    (void)key_length;
    (void)iv;
    (void)iv_length;
    (void)output;
    (void)output_capacity;
    if (written_out) {
        *written_out = 0u;
    }
    return 0;
}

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
) {
    (void)input;
    (void)input_length;
    (void)key;
    (void)key_length;
    (void)iv;
    (void)iv_length;
    (void)output;
    (void)output_capacity;
    if (written_out) {
        *written_out = 0u;
    }
    return 0;
}

#endif
