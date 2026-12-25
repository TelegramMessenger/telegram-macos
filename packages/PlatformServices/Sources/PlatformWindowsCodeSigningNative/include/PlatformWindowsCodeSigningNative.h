#ifndef PLATFORM_WINDOWS_CODE_SIGNING_NATIVE_H
#define PLATFORM_WINDOWS_CODE_SIGNING_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PlatformWindowsCodeIdentityData PlatformWindowsCodeIdentityData;

int32_t platform_windows_code_signing_verify_rsa_sha256(
    const uint8_t *signature,
    size_t signature_length,
    const uint8_t *message,
    size_t message_length,
    const uint8_t *certificate,
    size_t certificate_length
);

int32_t platform_windows_code_signing_verify_ecdsa_sha256(
    const uint8_t *signature_p1363_padded,
    size_t signature_length,
    const uint8_t *message,
    size_t message_length,
    const uint8_t *certificate,
    size_t certificate_length
);

PlatformWindowsCodeIdentityData *platform_windows_code_signing_read_identity(
    const uint16_t *path_utf16,
    size_t path_length
);

PlatformWindowsCodeIdentityData *platform_windows_code_signing_read_running_identity(void);

size_t platform_windows_code_signing_identity_identifier(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
);

size_t platform_windows_code_signing_identity_team(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
);

size_t platform_windows_code_signing_identity_certificate_name(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
);

size_t platform_windows_code_signing_identity_certificate(
    const PlatformWindowsCodeIdentityData *identity,
    uint8_t *buffer,
    size_t capacity
);

void platform_windows_code_signing_identity_free(PlatformWindowsCodeIdentityData *identity);

#ifdef __cplusplus
}
#endif

#endif
