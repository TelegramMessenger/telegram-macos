#include "EmojiEd25519.h"
#include <string.h>

#pragma GCC visibility push(hidden)
#include "../../../../submodules/Sparkle/Vendor/ed25519-sparkle/src/fe.c"
#include "../../../../submodules/Sparkle/Vendor/ed25519-sparkle/src/ge.c"
#include "../../../../submodules/Sparkle/Vendor/ed25519-sparkle/src/keypair.c"
#include "../../../../submodules/Sparkle/Vendor/ed25519-sparkle/src/sign.c"
#include "../../../../submodules/Sparkle/Vendor/ed25519-sparkle/src/verify.c"
#include "../../../../submodules/Sparkle/Vendor/ed25519-sparkle/src/sha512.c"
#pragma GCC visibility pop

void emoji_ed25519_sign(uint8_t signature[64], const uint8_t *message, size_t length, const uint8_t seed[32]) {
    uint8_t public_key[32], expanded[64];
    ed25519_create_keypair(public_key, expanded, seed);
    ed25519_sign(signature, message, length, public_key, expanded);
}

bool emoji_ed25519_verify(const uint8_t signature[64], const uint8_t *message, size_t length, const uint8_t public_key[32]) {
    uint8_t scalar[64] = {0};
    memcpy(scalar, signature + 32, 32);
    sc_reduce(scalar);
    if (memcmp(scalar, signature + 32, 32) != 0) return false;

    fe y, one, y_squared_minus_one;
    fe_frombytes(y, public_key);
    fe_sq(y_squared_minus_one, y);
    fe_1(one);
    fe_sub(y_squared_minus_one, y_squared_minus_one, one);
    uint8_t canonical[32];
    fe_tobytes(canonical, y);
    if (fe_isnonzero(y_squared_minus_one)) canonical[31] |= public_key[31] & 0x80;
    if (memcmp(canonical, public_key, 32) != 0) return false;

    return ed25519_verify(signature, message, length, public_key) == 1;
}
