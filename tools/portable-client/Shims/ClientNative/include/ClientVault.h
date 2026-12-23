#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { const uint8_t *_Nonnull data; size_t length; } ClientBytes;
typedef struct { uint8_t *_Nonnull data; size_t length; } ClientRoom;

bool client_passcode_seal(ClientBytes passcode, uint32_t rounds, ClientBytes data, ClientRoom record);
bool client_passcode_open(ClientBytes passcode, ClientBytes record, ClientRoom data);
bool client_key_seal(ClientBytes key, ClientBytes data, ClientRoom record);
bool client_key_open(ClientBytes key, ClientBytes record, ClientRoom data);
int64_t client_idle_screensaver(void);
int64_t client_idle_mutter(void);

static inline bool client_vault_seal(const uint8_t *_Nonnull secret, size_t secret_length, uint32_t rounds, const uint8_t *_Nonnull data, size_t length, uint8_t *_Nonnull record, size_t capacity) {
    ClientBytes from = {secret, secret_length}, plain = {data, length};
    ClientRoom to = {record, capacity};
    return rounds == 0 ? client_key_seal(from, plain, to) : client_passcode_seal(from, rounds, plain, to);
}

static inline bool client_vault_open(const uint8_t *_Nonnull secret, size_t secret_length, bool passcode, const uint8_t *_Nonnull record, size_t length, uint8_t *_Nonnull data, size_t capacity) {
    ClientBytes from = {secret, secret_length}, sealed = {record, length};
    ClientRoom to = {data, capacity};
    return passcode ? client_passcode_open(from, sealed, to) : client_key_open(from, sealed, to);
}
