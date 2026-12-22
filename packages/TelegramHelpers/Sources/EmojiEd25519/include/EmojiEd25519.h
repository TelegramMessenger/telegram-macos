#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

void emoji_ed25519_sign(uint8_t signature[64], const uint8_t *message, size_t length, const uint8_t seed[32]);
bool emoji_ed25519_verify(const uint8_t signature[64], const uint8_t *message, size_t length, const uint8_t public_key[32]);
