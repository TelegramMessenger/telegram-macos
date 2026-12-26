#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>

namespace call_engine {

inline void stretchLuma(const uint8_t *from, uint8_t *to, size_t count) {
    std::transform(from, from + count, to, [](int value) { return static_cast<uint8_t>(std::clamp(((value - 16) * 149 + 64) >> 7, 0, 255)); });
}

inline void stretchChroma(const uint8_t *from, uint8_t *to, size_t count) {
    std::transform(from, from + count, to, [](int value) { return static_cast<uint8_t>(std::clamp(value + (((value - 128) * 142 + 512) >> 10), 0, 255)); });
}

}
