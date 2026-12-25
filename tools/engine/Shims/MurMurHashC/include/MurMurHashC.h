#pragma once

#include <stdint.h>

int32_t murMurHashBytes32(const uint8_t *_Nullable bytes, int32_t length);
int32_t murMurHashString32(const char *_Nonnull s);
