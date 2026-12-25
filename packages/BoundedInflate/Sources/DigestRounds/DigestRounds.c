#include "DigestRounds.h"

#if defined(__x86_64__)
#include <cpuid.h>
#include <immintrin.h>
#elif defined(__aarch64__) && !defined(__APPLE__)
#include <arm_neon.h>
#if defined(_WIN32)
#include <windows.h>
#else
#include <sys/auxv.h>
#endif
#endif

#if defined(__x86_64__) || (defined(__aarch64__) && !defined(__APPLE__))
static const DigestWords constants[16] = {
    {0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5}, {0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5},
    {0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3}, {0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174},
    {0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc}, {0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da},
    {0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7}, {0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967},
    {0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13}, {0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85},
    {0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3}, {0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070},
    {0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5}, {0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3},
    {0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208}, {0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2},
};
#endif

#if defined(__x86_64__)
bool digestRoundsAreAvailable(void) {
    unsigned int a, b, c, d;
    if (!__get_cpuid(1, &a, &b, &c, &d) || !(c & bit_SSSE3) || !(c & bit_SSE4_1)) {
        return false;
    }
    return __get_cpuid_count(7, 0, &a, &b, &c, &d) && (b & (1u << 29));
}

DigestState digestStateFromWords(DigestWords abcd, DigestWords efgh) {
    return (DigestState) { {efgh.y, efgh.x, abcd.y, abcd.x}, {efgh.w, efgh.z, abcd.w, abcd.z} };
}

DigestState digestWordsFromState(DigestState state) {
    DigestWords feba = state.first, hgdc = state.second;
    return (DigestState) { {feba.w, feba.z, hgdc.w, hgdc.z}, {feba.y, feba.x, hgdc.y, hgdc.x} };
}

__attribute__((target("sha,sse4.1,ssse3")))
DigestState digestRounds(DigestState state, DigestWords m0, DigestWords m1, DigestWords m2, DigestWords m3) {
    const __m128i order = _mm_set_epi64x(0x0c0d0e0f08090a0b, 0x0405060700010203);
    __m128i words[4] = {
        _mm_shuffle_epi8((__m128i)m0, order), _mm_shuffle_epi8((__m128i)m1, order),
        _mm_shuffle_epi8((__m128i)m2, order), _mm_shuffle_epi8((__m128i)m3, order),
    };
    __m128i first = (__m128i)state.first, second = (__m128i)state.second;
#pragma clang loop unroll(full)
    for (int step = 0; step < 16; step++) {
        __m128i now = words[step & 3];
        if (step > 3) {
            __m128i last = words[(step + 3) & 3];
            now = _mm_add_epi32(_mm_sha256msg1_epu32(now, words[(step + 1) & 3]), _mm_alignr_epi8(last, words[(step + 2) & 3], 4));
            now = _mm_sha256msg2_epu32(now, last);
            words[step & 3] = now;
        }
        __m128i keyed = _mm_add_epi32(now, (__m128i)constants[step]);
        second = _mm_sha256rnds2_epu32(second, first, keyed);
        first = _mm_sha256rnds2_epu32(first, second, _mm_shuffle_epi32(keyed, 0x0e));
    }
    return (DigestState) {state.first + (DigestWords)first, state.second + (DigestWords)second};
}
#else
DigestState digestStateFromWords(DigestWords abcd, DigestWords efgh) {
    return (DigestState) {abcd, efgh};
}

DigestState digestWordsFromState(DigestState state) {
    return state;
}

#if defined(__aarch64__) && !defined(__APPLE__)
bool digestRoundsAreAvailable(void) {
#if defined(_WIN32)
    return IsProcessorFeaturePresent(PF_ARM_V8_CRYPTO_INSTRUCTIONS_AVAILABLE);
#else
    return getauxval(AT_HWCAP) & (1 << 6);
#endif
}

__attribute__((target("sha2")))
DigestState digestRounds(DigestState state, DigestWords m0, DigestWords m1, DigestWords m2, DigestWords m3) {
    uint32x4_t words[4] = {
        (uint32x4_t)vrev32q_u8((uint8x16_t)m0), (uint32x4_t)vrev32q_u8((uint8x16_t)m1),
        (uint32x4_t)vrev32q_u8((uint8x16_t)m2), (uint32x4_t)vrev32q_u8((uint8x16_t)m3),
    };
    uint32x4_t abcd = (uint32x4_t)state.first, efgh = (uint32x4_t)state.second;
#pragma clang loop unroll(full)
    for (int step = 0; step < 16; step++) {
        uint32x4_t now = words[step & 3];
        if (step > 3) {
            now = vsha256su1q_u32(vsha256su0q_u32(now, words[(step + 1) & 3]), words[(step + 2) & 3], words[(step + 3) & 3]);
            words[step & 3] = now;
        }
        uint32x4_t keyed = vaddq_u32(now, (uint32x4_t)constants[step]), before = abcd;
        abcd = vsha256hq_u32(abcd, efgh, keyed);
        efgh = vsha256h2q_u32(efgh, before, keyed);
    }
    return (DigestState) {state.first + (DigestWords)abcd, state.second + (DigestWords)efgh};
}
#else
bool digestRoundsAreAvailable(void) {
    return false;
}

DigestState digestRounds(DigestState state, DigestWords m0, DigestWords m1, DigestWords m2, DigestWords m3) {
    return state;
}
#endif
#endif
