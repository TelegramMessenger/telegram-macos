use telegram_theme_filter::ContentFilter;

type Weights = [[i64; 3]; 3];

fn weights(saturation: f64, tint: Option<u32>) -> Weights {
    std::array::from_fn(|row| {
        let scale = tint.map_or(1.0, |tint| f64::from(tint >> (16 - 8 * row) & 0xff) / 255.0);
        std::array::from_fn(|column| {
            let own = if row == column { saturation } else { 0.0 };
            ((own + (1.0 - saturation) * [0.299, 0.587, 0.114][column]) * scale * 1024.0).round() as i64
        })
    })
}

fn expected(pixel: [u8; 4], weights: &Weights) -> [u8; 4] {
    let [blue, green, red, alpha] = pixel;
    let level = |row: [i64; 3]| {
        let sum = row[0] * i64::from(red) + row[1] * i64::from(green) + row[2] * i64::from(blue);
        ((sum + 512) / 1024).clamp(0, 255) as u8
    };
    [level(weights[2]), level(weights[1]), level(weights[0]), alpha]
}

fn check(filters: &[(f64, Option<u32>)], original: &[u8], [width, height, stride]: [usize; 3]) {
    for &(saturation, tint) in filters {
        let weights = weights(saturation, tint);
        let mut pixels = original.to_vec();
        ContentFilter::new(saturation, tint).apply_bgra(&mut pixels, width, height, stride);
        let mut wanted = original.to_vec();
        for row in wanted.chunks_mut(stride).take(height) {
            for pixel in row[..width * 4].as_chunks_mut::<4>().0 {
                *pixel = expected(*pixel, &weights);
            }
        }
        assert!(pixels == wanted, "{saturation} {tint:x?} width {width} stride {stride} of {}", original.len());
    }
}

#[test]
fn every_pixel_follows_the_rounded_matrix() {
    let levels = [0u8, 1, 2, 17, 64, 127, 128, 200, 254, 255];
    let mut original = Vec::new();
    for blue in levels {
        for green in levels {
            for red in levels {
                original.extend([blue, green, red, blue ^ red]);
                if green == 17 {
                    original.extend([blue, green, red, 9, 0, 0, 0, red, blue, green, red, 255]);
                }
            }
        }
    }
    let filters = [(0.0, None), (0.37, None), (1.0, Some(0xff_ffff)), (0.8, Some(0x40_c0ff))];
    check(&filters, &original, [original.len() / 8, 2, original.len() / 2]);
}

#[test]
fn aligned_padded_and_unaligned_widths_match_rounded_matrix_and_preserve_padding() {
    let filters = [(0.0, None), (1.0, Some(0xe0_a060)), (0.37, Some(0x40_c0ff)), (0.0, Some(0xff_8000)), (0.55, None)];
    for width in [1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17] {
        for padding in [0, 1, 4, 7] {
            let stride = width * 4 + padding;
            let mut original = vec![0xa5; stride * 3];
            for (row, line) in original.chunks_mut(stride).enumerate() {
                for (column, pixel) in line[..width * 4].as_chunks_mut::<4>().0.iter_mut().enumerate() {
                    let level = |a: usize, b: usize, c: usize| (row * a + column * b + c) as u8;
                    *pixel = [level(53, 29, 17), level(71, 43, 9), level(97, 61, 3), level(37, 13, 1)];
                    if row == 1 && column < 4 {
                        pixel[..3].fill(0);
                    }
                }
            }
            check(&filters, &original, [width, 3, stride]);
        }
    }
}

#[test]
fn trailing_bytes_with_aligned_stride_match_rounded_matrix_and_stay_untouched() {
    let filters = [(0.0, None), (1.0, Some(0xe0_a060)), (0.37, Some(0x40_c0ff))];
    let (width, height, stride) = (36, 5, 152);
    for extra in [1, 2, 3] {
        let end = (height - 1) * stride + width * 4;
        let mut original = vec![0x5c; end + extra];
        for (row, line) in original[..end].chunks_mut(stride).enumerate() {
            for (column, pixel) in line[..width * 4].as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let level = |a: usize, b: usize, c: usize| (row * a + column * b + c) as u8;
                *pixel = [level(41, 19, extra), level(67, 23, 5), level(89, 31, 11), level(17, 13, 7)];
            }
        }
        for (index, byte) in original[end..].iter_mut().enumerate() {
            *byte = 0xe1 + index as u8;
        }
        check(&filters, &original, [width, height, stride]);
    }
}
