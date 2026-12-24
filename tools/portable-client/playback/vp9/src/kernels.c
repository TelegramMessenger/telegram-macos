/*
 *  Copyright (c) 2013 The WebM project authors. All Rights Reserved.
 *
 *  Use of this source code is governed by a BSD-style license
 *  that can be found in the LICENSE file in the root of the libvpx source
 *  tree. An additional intellectual property rights grant can be found
 *  in the file PATENTS.  All contributing project authors may
 *  be found in the AUTHORS file in the root of the libvpx source tree.
 */

#include "vpx_dsp/vpx_dsp_common.h"
#include "vpx_dsp/x86/convolve.h"

// The filters in vpx_subpixel_8t_intrin_ssse3.c and vpx_subpixel_8t_intrin_avx2.c call these kernels, which libvpx has only as assembly.
// This is the C code of vpx_dsp/vpx_convolve.c with a fixed width, so the compiler can vectorize it.
static inline void filter_block(const uint8_t *source, ptrdiff_t source_stride, ptrdiff_t step, uint8_t *output, ptrdiff_t output_stride, uint32_t height, const int16_t *filter, int width, int taps, int is_average) {
    for (ptrdiff_t y = 0; y < height; y++) {
        const uint8_t *from = source + y * source_stride;
        uint8_t *to = output + y * output_stride;
        uint8_t row[16];
        for (int x = 0; x < width; x++) {
            int sum = 0;
            for (int tap = 0; tap < taps; tap++) sum += from[x + tap * step] * filter[4 - taps / 2 + tap];
            row[x] = clip_pixel(ROUND_POWER_OF_TWO(sum, 7));
        }
        for (int x = 0; x < width; x++) to[x] = is_average ? ROUND_POWER_OF_TWO(to[x] + row[x], 1) : row[x];
    }
}

#define KERNEL(width, direction, taps, average, first, step, is_average) \
    filter8_1dfunction vpx_filter_block1d##width##_##direction##taps##average##_ssse3; \
    void vpx_filter_block1d##width##_##direction##taps##average##_ssse3(const uint8_t *source, ptrdiff_t source_stride, uint8_t *output, ptrdiff_t output_stride, uint32_t height, const int16_t *filter) { \
        filter_block(source - (first), source_stride, step, output, output_stride, height, filter, width, taps, is_average); \
    }
#define HORIZONTAL_AND_VERTICAL(width, taps, average, is_average) \
    KERNEL(width, h, taps, average, taps / 2 - 1, 1, is_average) \
    KERNEL(width, v, taps, average, 0, source_stride, is_average)
#define ALL_WIDTHS(taps, average, is_average) \
    HORIZONTAL_AND_VERTICAL(4, taps, average, is_average) \
    HORIZONTAL_AND_VERTICAL(8, taps, average, is_average) \
    HORIZONTAL_AND_VERTICAL(16, taps, average, is_average)

ALL_WIDTHS(2, , 0)
ALL_WIDTHS(2, _avg, 1)
ALL_WIDTHS(8, _avg, 1)
KERNEL(4, v, 8, , 0, source_stride, 0)

#define TWO_HALVES(direction) \
    filter8_1dfunction vpx_filter_block1d8_##direction##8_intrin_ssse3, vpx_filter_block1d16_##direction##8_ssse3; \
    void vpx_filter_block1d16_##direction##8_ssse3(const uint8_t *source, ptrdiff_t source_stride, uint8_t *output, ptrdiff_t output_stride, uint32_t height, const int16_t *filter) { \
        vpx_filter_block1d8_##direction##8_intrin_ssse3(source, source_stride, output, output_stride, height, filter); \
        vpx_filter_block1d8_##direction##8_intrin_ssse3(source + 8, source_stride, output + 8, output_stride, height, filter); \
    }
TWO_HALVES(h)
TWO_HALVES(v)
