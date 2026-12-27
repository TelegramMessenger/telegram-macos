#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ClientCallSound.h"
#include "ClientMicrophone.h"
#include "ClientOutput.h"
#include "ClientSound.h"

struct MTEngine;
struct pc_hash;
struct pc_bytes;

struct pc_hash *_Nullable pc_hash_create(int32_t kind);
void pc_hash_update(struct pc_hash *_Nonnull hash, const uint8_t *_Nullable data, size_t count);
void pc_hash_finish(struct pc_hash *_Nonnull hash, uint8_t *_Nullable out);
bool pc_aes_ige(bool encrypt, const uint8_t *_Nonnull key, size_t key_length, uint8_t *_Nonnull iv, uint8_t *_Nonnull data, size_t count);
bool pc_aes_cbc(bool encrypt, const uint8_t *_Nonnull key, size_t key_length, const uint8_t *_Nonnull iv, const uint8_t *_Nonnull data, uint8_t *_Nonnull out, size_t count);
bool pc_aes_ctr(const uint8_t *_Nonnull key, size_t key_length, const uint8_t *_Nonnull iv, const uint8_t *_Nonnull data, uint8_t *_Nonnull out, size_t count);
bool pc_pbkdf2_sha512(const uint8_t *_Nonnull password, size_t password_length, const uint8_t *_Nonnull salt, size_t salt_length, uint32_t rounds, uint8_t *_Nonnull out, size_t count);
bool pc_aes_gcm_seal(const uint8_t *_Nonnull key, size_t key_length, const uint8_t *_Nonnull nonce, size_t nonce_length, const uint8_t *_Nonnull context, size_t context_length, uint8_t *_Nonnull data, size_t count, uint8_t *_Nonnull tag);
bool pc_aes_gcm_open(const uint8_t *_Nonnull key, size_t key_length, const uint8_t *_Nonnull nonce, size_t nonce_length, const uint8_t *_Nonnull context, size_t context_length, uint8_t *_Nonnull data, size_t count, const uint8_t *_Nonnull tag);
bool pc_hkdf_sha256(const uint8_t *_Nonnull key, size_t key_length, const uint8_t *_Nonnull salt, size_t salt_length, const uint8_t *_Nonnull info, size_t info_length, uint8_t *_Nonnull out, size_t count);
bool pc_argon2id(const uint8_t *_Nonnull password, size_t password_length, const uint8_t *_Nonnull salt, size_t salt_length, uint32_t memory, uint32_t passes, uint32_t lanes, uint8_t *_Nonnull out, size_t count);
void pc_wipe(uint8_t *_Nonnull data, size_t count);
ptrdiff_t pc_big_combine(int32_t operation, const uint8_t *_Nonnull a, size_t a_length, const uint8_t *_Nonnull b, size_t b_length, const uint8_t *_Nullable modulus, size_t modulus_length, uint8_t *_Nonnull out, size_t capacity);
bool pc_big_is_safe_prime(const uint8_t *_Nonnull data, size_t count);
ptrdiff_t pc_rsa_oaep_encrypt(const uint8_t *_Nonnull n, size_t n_length, const uint8_t *_Nonnull e, size_t e_length, const uint8_t *_Nonnull data, size_t count, uint8_t *_Nonnull out, size_t capacity);
struct pc_bytes *_Nullable pc_gzip_decompress(const uint8_t *_Nonnull data, size_t count, size_t limit);
struct pc_bytes *_Nullable pc_gzip_compress(const uint8_t *_Nonnull data, size_t count);
size_t pc_bytes_length(const struct pc_bytes *_Nonnull bytes);
void pc_bytes_take(struct pc_bytes *_Nonnull bytes, uint8_t *_Nonnull out, size_t capacity);
uint32_t pc_crc32(const uint8_t *_Nullable data, size_t count);
typedef struct { uint8_t bytes[16]; } PCLocalAddress;
PCLocalAddress pc_local_address(void);
int32_t pc_qr_encode(const uint8_t *_Nonnull text, size_t count, uint8_t *_Nonnull out, size_t capacity);
void pc_carriers_attach(struct MTEngine *_Nonnull engine);
void pc_web_proxy_set(const uint8_t *_Nonnull address, size_t count);
void pc_web_proxy_want(bool wanted);
void pc_web_proxy_renew(void);
int32_t pc_proxy_check(int32_t kind, const uint8_t *_Nonnull place, size_t place_length, uint16_t port, const uint8_t *_Nonnull user, size_t user_length, const uint8_t *_Nonnull key, size_t key_length, int16_t datacenter, const uint8_t *_Nonnull address, size_t address_length);
bool pc_verify_x509_signature(int32_t algorithm, const uint8_t *_Nullable signature, size_t signature_length, const uint8_t *_Nullable message, size_t message_length, const uint8_t *_Nullable certificate, size_t certificate_length);
