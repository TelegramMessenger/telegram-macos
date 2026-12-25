#include <cstdint>
#include <cstring>
#if defined(__SSE2__) || defined(_M_X64)
#include <emmintrin.h>

template <int width>
static void weigh(uint8_t *pixels, const uint8_t *other, int32_t stride, int32_t height, int32_t weight, int32_t other_weight, int32_t round, int32_t shift, int32_t offset) {
    constexpr int step = width < 8 ? width : 8;
    const __m128i zero = _mm_setzero_si128(), rounding = _mm_set1_epi32(round), count = _mm_cvtsi32_si128(shift), offsets = _mm_set1_epi16((int16_t)offset);
    const __m128i weights = _mm_unpacklo_epi16(_mm_set1_epi16((int16_t)weight), _mm_set1_epi16((int16_t)other_weight));
    const auto load = [&](const uint8_t *source) {
        uint8_t bytes[16] = {};
        memcpy(bytes, source, step);
        return _mm_unpacklo_epi8(_mm_loadl_epi64((const __m128i *)bytes), zero);
    };
    const auto scale = [&](__m128i pairs) { return _mm_sra_epi32(_mm_add_epi32(_mm_madd_epi16(pairs, weights), rounding), count); };
    for (int32_t y = 0; y < height; y++, pixels += stride, other += stride) {
        for (int x = 0; x < width; x += step) {
            const __m128i first = load(pixels + x), second = load(other + x);
            const __m128i sums = _mm_packs_epi32(scale(_mm_unpacklo_epi16(first, second)), scale(_mm_unpackhi_epi16(first, second)));
            uint8_t bytes[16];
            _mm_storeu_si128((__m128i *)bytes, _mm_packus_epi16(_mm_adds_epi16(sums, offsets), zero));
            memcpy(pixels + x, bytes, step);
        }
    }
}
#else
template <int width>
static void weigh(uint8_t *pixels, const uint8_t *other, int32_t stride, int32_t height, int32_t weight, int32_t other_weight, int32_t round, int32_t shift, int32_t offset) {
    for (int32_t y = 0; y < height; y++, pixels += stride, other += stride) {
        uint8_t row[width];
        for (int x = 0; x < width; x++) {
            const int32_t value = ((pixels[x] * weight + other[x] * other_weight + round) >> shift) + offset;
            row[x] = (uint8_t)(value < 0 ? 0 : value > 255 ? 255 : value);
        }
        memcpy(pixels, row, width);
    }
}
#endif

template <int width>
static void average(uint8_t *pixels, const uint8_t *other, int32_t stride, int32_t height) {
    for (int32_t y = 0; y < height; y++, pixels += stride, other += stride) {
        uint8_t row[width];
        for (int x = 0; x < width; x++) row[x] = (uint8_t)((pixels[x] + other[x] + 1) >> 1);
        memcpy(pixels, row, width);
    }
}

extern "C" void playback_h264_weigh(uint8_t *pixels, const uint8_t *other, int32_t stride, int32_t width, int32_t height, int32_t weight, int32_t other_weight, int32_t round, int32_t shift, int32_t offset) {
    const auto run = width == 16 ? weigh<16> : width == 8 ? weigh<8> : width == 4 ? weigh<4> : weigh<2>;
    run(pixels, other, stride, height, weight, other_weight, round, shift, offset);
}

extern "C" void playback_h264_average(uint8_t *pixels, const uint8_t *other, int32_t stride, int32_t width, int32_t height) {
    const auto run = width == 16 ? average<16> : width == 8 ? average<8> : width == 4 ? average<4> : average<2>;
    run(pixels, other, stride, height);
}
