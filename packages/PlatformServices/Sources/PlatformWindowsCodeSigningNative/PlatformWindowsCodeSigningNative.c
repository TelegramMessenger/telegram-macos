#include "PlatformWindowsCodeSigningNative.h"

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wincrypt.h>
#include <wintrust.h>
#include <softpub.h>
#include <bcrypt.h>
#include <winver.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct PlatformWindowsCodeIdentityData {
    uint16_t *identifier;
    size_t identifier_length;
    uint16_t *team;
    size_t team_length;
    uint16_t *certificate_name;
    size_t certificate_name_length;
    uint8_t *certificate;
    size_t certificate_length;
};

static int compute_sha256(const uint8_t *message, size_t message_length, uint8_t digest[32]) {
    if (message_length > 0 && !message) {
        return 0;
    }
    BCRYPT_ALG_HANDLE alg = NULL;
    BCRYPT_HASH_HANDLE hash = NULL;
    PUCHAR object_buffer = NULL;
    int ok = 0;

    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, NULL, 0) != 0) {
        goto cleanup;
    }
    ULONG object_length = 0;
    ULONG result_length = 0;
    if (BCryptGetProperty(alg, BCRYPT_OBJECT_LENGTH, (PUCHAR)&object_length, sizeof(object_length), &result_length, 0) != 0 || object_length == 0) {
        goto cleanup;
    }
    object_buffer = (PUCHAR)malloc(object_length);
    if (!object_buffer) {
        goto cleanup;
    }
    if (BCryptCreateHash(alg, &hash, object_buffer, object_length, NULL, 0, 0) != 0) {
        goto cleanup;
    }

    size_t offset = 0;
    const size_t max_chunk = 0x40000000u;
    while (offset < message_length) {
        size_t chunk = message_length - offset;
        if (chunk > max_chunk) {
            chunk = max_chunk;
        }
        if (BCryptHashData(hash, (PUCHAR)(message + offset), (ULONG)chunk, 0) != 0) {
            goto cleanup;
        }
        offset += chunk;
    }
    if (BCryptFinishHash(hash, digest, 32u, 0) != 0) {
        goto cleanup;
    }
    ok = 1;

cleanup:
    if (hash) {
        BCryptDestroyHash(hash);
    }
    free(object_buffer);
    if (alg) {
        BCryptCloseAlgorithmProvider(alg, 0);
    }
    return ok;
}

static int read_der_length(const uint8_t *data, size_t size, size_t *offset, size_t *length_out) {
    if (*offset >= size) {
        return 0;
    }
    uint8_t first = data[*offset];
    (*offset)++;
    if (first < 0x80u) {
        *length_out = (size_t)first;
        return 1;
    }
    if (first == 0x80u) {
        return 0;
    }
    size_t octets = (size_t)(first & 0x7fu);
    if (octets > 2u || *offset + octets > size) {
        return 0;
    }
    size_t value = 0;
    for (size_t i = 0; i < octets; i++) {
        value = (value << 8) | (size_t)data[*offset + i];
    }
    *offset += octets;
    if (octets == 1u && value < 0x80u) {
        return 0;
    }
    if (octets == 2u && value < 0x100u) {
        return 0;
    }
    *length_out = value;
    return 1;
}

static int read_der_positive_integer(
    const uint8_t *data,
    size_t end,
    size_t *offset,
    uint8_t *out,
    size_t coord_length
) {
    if (*offset >= end || data[*offset] != 0x02u) {
        return 0;
    }
    (*offset)++;
    size_t length = 0;
    if (!read_der_length(data, end, offset, &length)) {
        return 0;
    }
    if (length == 0 || *offset + length > end) {
        return 0;
    }
    const uint8_t *bytes = data + *offset;
    *offset += length;
    if ((bytes[0] & 0x80u) != 0) {
        return 0;
    }
    if (length > 1u && bytes[0] == 0x00u) {
        if ((bytes[1] & 0x80u) == 0) {
            return 0;
        }
        bytes++;
        length--;
    }
    int non_zero = 0;
    for (size_t i = 0; i < length; i++) {
        if (bytes[i] != 0) {
            non_zero = 1;
            break;
        }
    }
    if (!non_zero || length > coord_length) {
        return 0;
    }
    memset(out, 0, coord_length - length);
    memcpy(out + (coord_length - length), bytes, length);
    return 1;
}

static int parse_ecdsa_der_to_p1363(
    const uint8_t *der,
    size_t der_length,
    uint8_t *p1363,
    size_t coord_length
) {
    if (!der || !p1363 || coord_length == 0 || coord_length > 66u || der_length < 8u || der_length > 256u) {
        return 0;
    }
    size_t offset = 0;
    if (der[offset++] != 0x30u) {
        return 0;
    }
    size_t seq_length = 0;
    if (!read_der_length(der, der_length, &offset, &seq_length)) {
        return 0;
    }
    if (offset + seq_length != der_length) {
        return 0;
    }
    if (!read_der_positive_integer(der, der_length, &offset, p1363, coord_length)) {
        return 0;
    }
    if (!read_der_positive_integer(der, der_length, &offset, p1363 + coord_length, coord_length)) {
        return 0;
    }
    return offset == der_length;
}

static int key_algorithm_matches(BCRYPT_KEY_HANDLE key, int is_ecdsa) {
    wchar_t name[64];
    ULONG result_length = 0;
    memset(name, 0, sizeof(name));
    if (BCryptGetProperty(key, BCRYPT_ALGORITHM_NAME, (PUCHAR)name, (ULONG)(sizeof(name) - sizeof(wchar_t)), &result_length, 0) != 0) {
        return 0;
    }
    if (!is_ecdsa) {
        return wcscmp(name, BCRYPT_RSA_ALGORITHM) == 0;
    }
    return wcscmp(name, BCRYPT_ECDSA_ALGORITHM) == 0 ||
           wcscmp(name, BCRYPT_ECDSA_P256_ALGORITHM) == 0 ||
           wcscmp(name, BCRYPT_ECDSA_P384_ALGORITHM) == 0 ||
           wcscmp(name, BCRYPT_ECDSA_P521_ALGORITHM) == 0;
}

static int import_certificate_public_key(
    const uint8_t *certificate,
    size_t certificate_length,
    const char *expected_oid,
    int is_ecdsa,
    BCRYPT_KEY_HANDLE *key_out
) {
    if (!certificate || certificate_length == 0 || certificate_length > 65536u || !key_out) {
        return 0;
    }
    *key_out = NULL;
    PCCERT_CONTEXT cert = CertCreateCertificateContext(X509_ASN_ENCODING, certificate, (DWORD)certificate_length);
    if (!cert) {
        return 0;
    }
    int ok = 0;
    if (cert->cbCertEncoded == (DWORD)certificate_length &&
        cert->pCertInfo &&
        cert->pCertInfo->SubjectPublicKeyInfo.Algorithm.pszObjId &&
        strcmp(cert->pCertInfo->SubjectPublicKeyInfo.Algorithm.pszObjId, expected_oid) == 0) {
        BCRYPT_KEY_HANDLE key = NULL;
        if (CryptImportPublicKeyInfoEx2(X509_ASN_ENCODING, &cert->pCertInfo->SubjectPublicKeyInfo, 0, NULL, &key) && key) {
            if (key_algorithm_matches(key, is_ecdsa)) {
                *key_out = key;
                ok = 1;
            } else {
                BCryptDestroyKey(key);
            }
        }
    }
    CertFreeCertificateContext(cert);
    return ok;
}

int32_t platform_windows_code_signing_verify_rsa_sha256(
    const uint8_t *signature,
    size_t signature_length,
    const uint8_t *message,
    size_t message_length,
    const uint8_t *certificate,
    size_t certificate_length
) {
    if (!signature || signature_length == 0 || signature_length > 8192u) {
        return 0;
    }
    uint8_t digest[32];
    if (!compute_sha256(message, message_length, digest)) {
        return 0;
    }
    BCRYPT_KEY_HANDLE key = NULL;
    if (!import_certificate_public_key(certificate, certificate_length, szOID_RSA_RSA, 0, &key)) {
        return 0;
    }
    BCRYPT_PKCS1_PADDING_INFO padding;
    padding.pszAlgId = BCRYPT_SHA256_ALGORITHM;
    NTSTATUS status = BCryptVerifySignature(
        key,
        &padding,
        digest,
        32u,
        (PUCHAR)signature,
        (ULONG)signature_length,
        BCRYPT_PAD_PKCS1
    );
    BCryptDestroyKey(key);
    return status == 0 ? 1 : 0;
}

int32_t platform_windows_code_signing_verify_ecdsa_sha256(
    const uint8_t *signature_der,
    size_t signature_der_length,
    const uint8_t *message,
    size_t message_length,
    const uint8_t *certificate,
    size_t certificate_length
) {
    if (!signature_der || signature_der_length < 8u || signature_der_length > 256u) {
        return 0;
    }
    uint8_t digest[32];
    if (!compute_sha256(message, message_length, digest)) {
        return 0;
    }
    BCRYPT_KEY_HANDLE key = NULL;
    if (!import_certificate_public_key(certificate, certificate_length, szOID_ECC_PUBLIC_KEY, 1, &key)) {
        return 0;
    }
    ULONG key_bits = 0;
    ULONG result_length = 0;
    int32_t verified = 0;
    if (BCryptGetProperty(key, BCRYPT_KEY_LENGTH, (PUCHAR)&key_bits, sizeof(key_bits), &result_length, 0) == 0 && key_bits > 0) {
        size_t coord_length = ((size_t)key_bits + 7u) / 8u;
        uint8_t p1363[132];
        if (coord_length <= 66u && parse_ecdsa_der_to_p1363(signature_der, signature_der_length, p1363, coord_length)) {
            NTSTATUS status = BCryptVerifySignature(
                key,
                NULL,
                digest,
                32u,
                p1363,
                (ULONG)(coord_length * 2u),
                0
            );
            verified = status == 0 ? 1 : 0;
        }
    }
    BCryptDestroyKey(key);
    return verified;
}

static int duplicate_trimmed_utf16(const wchar_t *text, size_t max_chars, uint16_t **out_units, size_t *out_length) {
    if (!text || max_chars == 0) {
        return 0;
    }
    size_t start = 0;
    size_t length = wcsnlen(text, max_chars);
    while (start < length && (text[start] == L' ' || text[start] == L'\t' || text[start] == L'\r' || text[start] == L'\n')) {
        start++;
    }
    while (length > start && (text[length - 1] == L' ' || text[length - 1] == L'\t' || text[length - 1] == L'\r' || text[length - 1] == L'\n')) {
        length--;
    }
    size_t trimmed = length - start;
    if (trimmed == 0) {
        return 0;
    }
    uint16_t *copy = (uint16_t *)malloc(trimmed * sizeof(uint16_t));
    if (!copy) {
        return 0;
    }
    memcpy(copy, text + start, trimmed * sizeof(uint16_t));
    *out_units = copy;
    *out_length = trimmed;
    return 1;
}

static int read_cert_name(PCCERT_CONTEXT cert, DWORD type, void *type_para, uint16_t **out_units, size_t *out_length) {
    DWORD needed = CertGetNameStringW(cert, type, 0, type_para, NULL, 0);
    if (needed <= 1u || needed > 4096u) {
        return 0;
    }
    wchar_t *buffer = (wchar_t *)malloc((size_t)needed * sizeof(wchar_t));
    if (!buffer) {
        return 0;
    }
    DWORD written = CertGetNameStringW(cert, type, 0, type_para, buffer, needed);
    int ok = 0;
    if (written > 1u && written <= needed) {
        ok = duplicate_trimmed_utf16(buffer, (size_t)(written - 1u), out_units, out_length);
    }
    free(buffer);
    return ok;
}

static int query_version_string(
    const void *version_data,
    WORD lang,
    WORD codepage,
    const wchar_t *key,
    uint16_t **out_units,
    size_t *out_length
) {
    wchar_t sub_block[96];
    int formatted = _snwprintf_s(sub_block, 96u, _TRUNCATE, L"\\StringFileInfo\\%04x%04x\\%ls", (unsigned int)lang, (unsigned int)codepage, key);
    if (formatted <= 0) {
        return 0;
    }
    LPVOID value = NULL;
    UINT value_length = 0;
    if (!VerQueryValueW(version_data, sub_block, &value, &value_length) || !value || value_length == 0) {
        return 0;
    }
    return duplicate_trimmed_utf16((const wchar_t *)value, (size_t)value_length, out_units, out_length);
}

static int read_version_identifier(const wchar_t *path, uint16_t **out_units, size_t *out_length) {
    DWORD unused_handle = 0;
    DWORD info_size = GetFileVersionInfoSizeExW(FILE_VER_GET_NEUTRAL, path, &unused_handle);
    if (info_size == 0 || info_size > 16u * 1024u * 1024u) {
        return 0;
    }
    void *info = malloc(info_size);
    if (!info) {
        return 0;
    }
    int ok = 0;
    if (GetFileVersionInfoExW(FILE_VER_GET_NEUTRAL, path, 0, info_size, info)) {
        typedef struct {
            WORD language;
            WORD codepage;
        } Translation;
        Translation *translations = NULL;
        UINT translations_bytes = 0;
        size_t translation_count = 0;
        if (VerQueryValueW(info, L"\\VarFileInfo\\Translation", (LPVOID *)&translations, &translations_bytes) &&
            translations && translations_bytes >= sizeof(Translation)) {
            translation_count = translations_bytes / sizeof(Translation);
        }
        const wchar_t *keys[2] = { L"InternalName", L"OriginalFilename" };
        for (size_t k = 0; k < 2u && !ok; k++) {
            for (size_t i = 0; i < translation_count && !ok; i++) {
                ok = query_version_string(info, translations[i].language, translations[i].codepage, keys[k], out_units, out_length);
            }
            if (!ok) {
                ok = query_version_string(info, 0x0409u, 0x04b0u, keys[k], out_units, out_length);
            }
            if (!ok) {
                ok = query_version_string(info, 0x0409u, 0x04e4u, keys[k], out_units, out_length);
            }
            if (!ok) {
                ok = query_version_string(info, 0x0000u, 0x04b0u, keys[k], out_units, out_length);
            }
        }
    }
    free(info);
    return ok;
}

static int read_opus_program_name(const CRYPT_PROVIDER_SGNR *signer, uint16_t **out_units, size_t *out_length) {
    if (!signer || !signer->psSigner) {
        return 0;
    }
    const CRYPT_ATTRIBUTES *attrs = &signer->psSigner->AuthAttrs;
    for (DWORD i = 0; i < attrs->cAttr; i++) {
        if (!attrs->rgAttr[i].pszObjId || strcmp(attrs->rgAttr[i].pszObjId, SPC_SP_OPUS_INFO_OBJID) != 0) {
            continue;
        }
        if (attrs->rgAttr[i].cValue == 0 || !attrs->rgAttr[i].rgValue) {
            continue;
        }
        SPC_SP_OPUS_INFO *opus = NULL;
        DWORD opus_size = 0;
        if (CryptDecodeObjectEx(
                X509_ASN_ENCODING | PKCS_7_ASN_ENCODING,
                SPC_SP_OPUS_INFO_OBJID,
                attrs->rgAttr[i].rgValue[0].pbData,
                attrs->rgAttr[i].rgValue[0].cbData,
                CRYPT_DECODE_ALLOC_FLAG,
                NULL,
                &opus,
                &opus_size) && opus) {
            int ok = 0;
            if (opus->pwszProgramName) {
                ok = duplicate_trimmed_utf16(opus->pwszProgramName, 1024u, out_units, out_length);
            }
            LocalFree(opus);
            if (ok) {
                return 1;
            }
        }
    }
    return 0;
}

static wchar_t *resolve_final_path(HANDLE file) {
    DWORD needed = GetFinalPathNameByHandleW(file, NULL, 0, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
    if (needed == 0 || needed > 32768u) {
        return NULL;
    }
    wchar_t *buffer = (wchar_t *)malloc((size_t)needed * sizeof(wchar_t));
    if (!buffer) {
        return NULL;
    }
    DWORD written = GetFinalPathNameByHandleW(file, buffer, needed, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
    if (written == 0 || written >= needed) {
        free(buffer);
        return NULL;
    }
    buffer[written] = 0;
    return buffer;
}

PlatformWindowsCodeIdentityData *platform_windows_code_signing_read_identity(
    const uint16_t *path_utf16,
    size_t path_length
) {
    if (!path_utf16 || path_length == 0 || path_length > 32767u) {
        return NULL;
    }
    for (size_t i = 0; i < path_length; i++) {
        if (path_utf16[i] == 0) {
            return NULL;
        }
    }

    wchar_t *path = (wchar_t *)malloc((path_length + 1u) * sizeof(wchar_t));
    if (!path) {
        return NULL;
    }
    memcpy(path, path_utf16, path_length * sizeof(uint16_t));
    path[path_length] = 0;

    HANDLE file = CreateFileW(
        path,
        GENERIC_READ,
        FILE_SHARE_READ,
        NULL,
        OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT,
        NULL
    );
    free(path);
    if (file == INVALID_HANDLE_VALUE) {
        return NULL;
    }

    BY_HANDLE_FILE_INFORMATION file_info_data;
    if (GetFileType(file) != FILE_TYPE_DISK ||
        !GetFileInformationByHandle(file, &file_info_data) ||
        (file_info_data.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) != 0) {
        CloseHandle(file);
        return NULL;
    }

    wchar_t *final_path = resolve_final_path(file);
    if (!final_path) {
        CloseHandle(file);
        return NULL;
    }

    GUID action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    WINTRUST_FILE_INFO file_info;
    memset(&file_info, 0, sizeof(file_info));
    file_info.cbStruct = sizeof(file_info);
    file_info.pcwszFilePath = final_path;
    file_info.hFile = file;

    WINTRUST_DATA trust_data;
    memset(&trust_data, 0, sizeof(trust_data));
    trust_data.cbStruct = sizeof(trust_data);
    trust_data.dwUIChoice = WTD_UI_NONE;
    trust_data.fdwRevocationChecks = WTD_REVOKE_NONE;
    trust_data.dwUnionChoice = WTD_CHOICE_FILE;
    trust_data.pFile = &file_info;
    trust_data.dwStateAction = WTD_STATEACTION_VERIFY;
    trust_data.dwProvFlags = WTD_REVOCATION_CHECK_NONE | WTD_CACHE_ONLY_URL_RETRIEVAL;

    LONG trust_status = WinVerifyTrust((HWND)INVALID_HANDLE_VALUE, &action, &trust_data);
    PlatformWindowsCodeIdentityData *result = NULL;

    if (trust_status == ERROR_SUCCESS && trust_data.hWVTStateData) {
        CRYPT_PROVIDER_DATA *prov_data = WTHelperProvDataFromStateData(trust_data.hWVTStateData);
        CRYPT_PROVIDER_SGNR *signer = prov_data ? WTHelperGetProvSignerFromChain(prov_data, 0, FALSE, 0) : NULL;
        CRYPT_PROVIDER_CERT *prov_cert = signer ? WTHelperGetProvCertFromChain(signer, 0) : NULL;
        PCCERT_CONTEXT cert = (prov_cert && prov_cert->pCert && prov_cert->pCert->pbCertEncoded && prov_cert->pCert->cbCertEncoded > 0) ? prov_cert->pCert : NULL;

        if (cert) {
            result = (PlatformWindowsCodeIdentityData *)calloc(1u, sizeof(PlatformWindowsCodeIdentityData));
            if (result) {
                int have_cert = 0;
                result->certificate = (uint8_t *)malloc(cert->cbCertEncoded);
                if (result->certificate) {
                    memcpy(result->certificate, cert->pbCertEncoded, cert->cbCertEncoded);
                    result->certificate_length = cert->cbCertEncoded;
                    have_cert = 1;
                }
                (void)read_cert_name(cert, CERT_NAME_SIMPLE_DISPLAY_TYPE, NULL, &result->certificate_name, &result->certificate_name_length);
                int have_team = read_cert_name(cert, CERT_NAME_ATTR_TYPE, (void *)szOID_ORGANIZATION_NAME, &result->team, &result->team_length);
                if (!have_team && result->certificate_name && result->certificate_name_length > 0) {
                    result->team = (uint16_t *)malloc(result->certificate_name_length * sizeof(uint16_t));
                    if (result->team) {
                        memcpy(result->team, result->certificate_name, result->certificate_name_length * sizeof(uint16_t));
                        result->team_length = result->certificate_name_length;
                        have_team = 1;
                    }
                }
                int have_id = read_version_identifier(final_path, &result->identifier, &result->identifier_length);
                if (!have_id) {
                    have_id = read_opus_program_name(signer, &result->identifier, &result->identifier_length);
                }
                if (!have_cert || !have_team || !have_id) {
                    platform_windows_code_signing_identity_free(result);
                    result = NULL;
                }
            }
        }
    }

    trust_data.dwStateAction = WTD_STATEACTION_CLOSE;
    (void)WinVerifyTrust((HWND)INVALID_HANDLE_VALUE, &action, &trust_data);
    CloseHandle(file);
    free(final_path);
    return result;
}

PlatformWindowsCodeIdentityData *platform_windows_code_signing_read_running_identity(void) {
    size_t capacity = 512u;
    while (capacity <= 32768u) {
        wchar_t *buffer = (wchar_t *)malloc(capacity * sizeof(wchar_t));
        if (!buffer) {
            return NULL;
        }
        DWORD written = GetModuleFileNameW(NULL, buffer, (DWORD)capacity);
        if (written == 0) {
            free(buffer);
            return NULL;
        }
        if ((size_t)written < capacity) {
            PlatformWindowsCodeIdentityData *identity = platform_windows_code_signing_read_identity((const uint16_t *)buffer, (size_t)written);
            free(buffer);
            return identity;
        }
        free(buffer);
        capacity *= 2u;
    }
    return NULL;
}

static size_t copy_u16(const uint16_t *source, size_t length, uint16_t *buffer, size_t capacity) {
    if (buffer && capacity > 0 && source && length > 0) {
        size_t count = length < capacity ? length : capacity;
        memcpy(buffer, source, count * sizeof(uint16_t));
    }
    return length;
}

size_t platform_windows_code_signing_identity_identifier(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
) {
    return identity ? copy_u16(identity->identifier, identity->identifier_length, buffer, capacity) : 0u;
}

size_t platform_windows_code_signing_identity_team(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
) {
    return identity ? copy_u16(identity->team, identity->team_length, buffer, capacity) : 0u;
}

size_t platform_windows_code_signing_identity_certificate_name(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
) {
    return identity ? copy_u16(identity->certificate_name, identity->certificate_name_length, buffer, capacity) : 0u;
}

size_t platform_windows_code_signing_identity_certificate(
    const PlatformWindowsCodeIdentityData *identity,
    uint8_t *buffer,
    size_t capacity
) {
    if (!identity) {
        return 0u;
    }
    if (buffer && capacity > 0 && identity->certificate && identity->certificate_length > 0) {
        size_t count = identity->certificate_length < capacity ? identity->certificate_length : capacity;
        memcpy(buffer, identity->certificate, count);
    }
    return identity->certificate_length;
}

void platform_windows_code_signing_identity_free(PlatformWindowsCodeIdentityData *identity) {
    if (!identity) {
        return;
    }
    free(identity->identifier);
    free(identity->team);
    free(identity->certificate_name);
    free(identity->certificate);
    free(identity);
}

#else

struct PlatformWindowsCodeIdentityData {
    uint8_t unused;
};

int32_t platform_windows_code_signing_verify_rsa_sha256(
    const uint8_t *signature,
    size_t signature_length,
    const uint8_t *message,
    size_t message_length,
    const uint8_t *certificate,
    size_t certificate_length
) {
    (void)signature;
    (void)signature_length;
    (void)message;
    (void)message_length;
    (void)certificate;
    (void)certificate_length;
    return 0;
}

int32_t platform_windows_code_signing_verify_ecdsa_sha256(
    const uint8_t *signature_der,
    size_t signature_der_length,
    const uint8_t *message,
    size_t message_length,
    const uint8_t *certificate,
    size_t certificate_length
) {
    (void)signature_der;
    (void)signature_der_length;
    (void)message;
    (void)message_length;
    (void)certificate;
    (void)certificate_length;
    return 0;
}

PlatformWindowsCodeIdentityData *platform_windows_code_signing_read_identity(
    const uint16_t *path_utf16,
    size_t path_length
) {
    (void)path_utf16;
    (void)path_length;
    return NULL;
}

PlatformWindowsCodeIdentityData *platform_windows_code_signing_read_running_identity(void) {
    return NULL;
}

size_t platform_windows_code_signing_identity_identifier(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
) {
    (void)identity;
    (void)buffer;
    (void)capacity;
    return 0u;
}

size_t platform_windows_code_signing_identity_team(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
) {
    (void)identity;
    (void)buffer;
    (void)capacity;
    return 0u;
}

size_t platform_windows_code_signing_identity_certificate_name(
    const PlatformWindowsCodeIdentityData *identity,
    uint16_t *buffer,
    size_t capacity
) {
    (void)identity;
    (void)buffer;
    (void)capacity;
    return 0u;
}

size_t platform_windows_code_signing_identity_certificate(
    const PlatformWindowsCodeIdentityData *identity,
    uint8_t *buffer,
    size_t capacity
) {
    (void)identity;
    (void)buffer;
    (void)capacity;
    return 0u;
}

void platform_windows_code_signing_identity_free(PlatformWindowsCodeIdentityData *identity) {
    (void)identity;
}

#endif
