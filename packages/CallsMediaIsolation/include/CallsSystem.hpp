#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#include <pthread.h>
#include <time.h>
#else
#include <chrono>
#include <openssl/sha.h>
#endif

namespace calls {

using Digest = std::array<unsigned char, 32>;

#ifdef __APPLE__
inline uint64_t uptime() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
inline bool onMainThread() { return pthread_main_np(); }
#else
inline uint64_t uptime() { return uint64_t(std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count()); }
inline bool onMainThread() { return false; }
#endif

inline Digest digest(const uint8_t *bytes, size_t size) {
    Digest value;
#ifdef __APPLE__
    CC_SHA256(bytes, CC_LONG(size), value.data());
#else
    SHA256_CTX state;
    SHA256_Init(&state);
    SHA256_Update(&state, bytes, size);
    SHA256_Final(value.data(), &state);
#endif
    return value;
}

}
