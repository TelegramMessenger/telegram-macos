#![forbid(unsafe_code)]

use telegram_picture_filters::{
    ColorCube, Curve, Gaussian, HighlightsAndShadows, Ink, Rect, VignetteAndGrain, WhiteBalance, ink_to_rgba, limited,
    rgba_to_ink,
};

struct Rng {
    state: u64,
}

impl Rng {
    fn next(&mut self) -> u64 {
        self.state ^= self.state << 13;
        self.state ^= self.state >> 7;
        self.state ^= self.state << 17;
        self.state
    }
    fn unit(&mut self) -> f32 {
        (self.next() & 0xffff) as f32 / 65535.0
    }
}

fn same(a: Ink, b: Ink) -> bool {
    (0..4).all(|i| a[i].to_bits() == b[i].to_bits())
}

fn plain_gaussian(g: &Gaussian, mut pixel: impl FnMut(isize, isize) -> Ink) -> Vec<Ink> {
    let w = g.width();
    let h = g.height();
    let weights = g.weights();
    let radius = weights.len() - 1;
    let mut output = vec![[0.0f32; 4]; w * h];
    let mut line = vec![[0.0f32; 4]; w.max(h) + 2 * radius];
    let filter_line = |line: &mut [Ink], output: &mut [Ink], length: usize, start: usize, stride: usize| {
        let first = line[radius];
        let last = line[radius + length - 1];
        for i in 0..radius {
            line[i] = first;
            line[radius + length + i] = last;
        }
        for i in 0..length {
            let center = i + radius;
            let mut color = [
                line[center][0] * weights[0],
                line[center][1] * weights[0],
                line[center][2] * weights[0],
                line[center][3] * weights[0],
            ];
            for k in 1..=radius {
                for ch in 0..4 {
                    color[ch] += (line[center - k][ch] + line[center + k][ch]) * weights[k];
                }
            }
            output[start + i * stride] = color;
        }
    };
    if g.step() > 1 {
        g.downsample(&mut pixel, &mut output);
    }
    for y in 0..h {
        for x in 0..w {
            line[radius + x] = if g.step() == 1 { pixel(x as isize, y as isize) } else { output[y * w + x] };
        }
        filter_line(&mut line, &mut output, w, y * w, 1);
    }
    for x in 0..w {
        for y in 0..h {
            line[radius + y] = output[y * w + x];
        }
        filter_line(&mut line, &mut output, h, x, w);
    }
    output
}

fn plain_cube_lookup(cube: &ColorCube, pixel: Ink) -> Ink {
    let dim = cube.dimension();
    let colors = cube.colors();
    let coord = |channel: f32| -> (usize, f32) {
        let clamped = if channel >= 0.0 { channel } else { 0.0 };
        let value = (if clamped < 1.0 { clamped } else { 1.0 }) * (dim - 1) as f32;
        let cell = (value as usize).min(dim - 2);
        (cell, value - cell as f32)
    };
    let (r, x) = coord(pixel[0]);
    let (g, y) = coord(pixel[1]);
    let (b, z) = coord(pixel[2]);
    let row = |index: usize| -> Ink {
        let a = colors[index];
        let b = colors[index + 1];
        [a[0] + (b[0] - a[0]) * x, a[1] + (b[1] - a[1]) * x, a[2] + (b[2] - a[2]) * x, a[3] + (b[3] - a[3]) * x]
    };
    let plane = |index: usize| -> Ink {
        let first = row(index);
        let second = row(index + dim);
        [
            first[0] + (second[0] - first[0]) * y,
            first[1] + (second[1] - first[1]) * y,
            first[2] + (second[2] - first[2]) * y,
            first[3] + (second[3] - first[3]) * y,
        ]
    };
    let index = (b * dim + g) * dim + r;
    let first = plane(index);
    let second = plane(index + dim * dim);
    [
        first[0] + (second[0] - first[0]) * z,
        first[1] + (second[1] - first[1]) * z,
        first[2] + (second[2] - first[2]) * z,
        first[3] + (second[3] - first[3]) * z,
    ]
}

fn make_pixels(width: usize, height: usize, seed: u64) -> Vec<Ink> {
    let mut rng = Rng { state: seed | 1 };
    (0..width * height).map(|_| [rng.unit(), rng.unit(), rng.unit(), rng.unit()]).collect()
}

fn make_cube_data(dimension: usize, seed: u64) -> Vec<u8> {
    let mut rng = Rng { state: seed | 1 };
    let mut data = Vec::with_capacity(dimension * dimension * dimension * 16);
    for _ in 0..dimension * dimension * dimension {
        let alpha = rng.unit();
        for v in [rng.unit() * alpha, rng.unit() * alpha, rng.unit() * alpha, alpha] {
            data.extend_from_slice(&v.to_le_bytes());
        }
    }
    data
}

#[test]
fn gaussian_matches_the_plain_loop_bit_for_bit() {
    let sizes = [(1, 1), (1, 7), (7, 1), (3, 5), (64, 48), (131, 67)];
    let sigmas = [0.4, 1.0, 2.5, 8.0, 30.0, 83.0];
    for (width, height) in sizes {
        let source = make_pixels(width, height, (width * 1000 + height) as u64 ^ 0x1234);
        let sample = |x: isize, y: isize| {
            let cx = x.clamp(0, width as isize - 1) as usize;
            let cy = y.clamp(0, height as isize - 1) as usize;
            source[cy * width + cx]
        };
        for sigma in sigmas {
            let blur = Gaussian::new(width, height, sigma, 1, |_, _| true).unwrap();
            let expected = plain_gaussian(&blur, sample);
            let result = blur.apply(sample);
            assert_eq!(result.len(), expected.len());
            for (i, (&got, &want)) in result.iter().zip(expected.iter()).enumerate() {
                assert!(same(got, want), "Gaussian mismatch {width}x{height} sigma {sigma} at {i}");
            }
            assert_eq!(blur.step() > 1, sigma > 64.0);
        }
    }
}

#[test]
fn gaussian_reads_each_row_once_and_reuses_the_reduced_input_line() {
    use std::sync::atomic::{AtomicUsize, Ordering};

    for (width, height, w, h) in [
        (1, 1, 1, 1),
        (1, 43, 1, 43),
        (49, 1, 49, 1),
        (67, 35, 67, 35),
        (513, 259, 513, 259),
        (7, 4, 3, 11),
        (4, 9, 11, 3),
    ] {
        let mut pixels = make_pixels(width, height, 841);
        for row in pixels.chunks_exact_mut(width).step_by(2) {
            row[width - 1] = [0.0; 4];
        }
        for step in [1, 2, 4, 8, 16] {
            let mut choice = 1;
            let sigma = 1.5 * step as f64;
            let kernel = Gaussian::new(w, h, sigma, 1, |_, _| {
                let accept = choice == step;
                choice *= 2;
                accept
            })
            .unwrap();
            assert_eq!(kernel.step(), step);
            let reads = AtomicUsize::new(0);
            let result = kernel
                .apply_rows(width, height, || {
                    let reads = &reads;
                    let pixels = &pixels;
                    let mut scratch = None;
                    move |y, row: &mut [Ink]| {
                        assert_eq!(reads.fetch_add(1, Ordering::Relaxed), y);
                        if step > 1 {
                            assert_eq!(*scratch.get_or_insert(row.as_ptr()), row.as_ptr());
                        }
                        let n = width - usize::from(y % 2 == 0);
                        row[..n].copy_from_slice(&pixels[y * width..y * width + n]);
                    }
                })
                .unwrap();
            assert_eq!(reads.into_inner(), height);
            let expected = plain_gaussian(&kernel, |x, y| {
                let x = x.clamp(0, width as isize - 1) as usize;
                let y = y.clamp(0, height as isize - 1) as usize;
                pixels[y * width + x]
            });
            let slice = kernel.apply_slice(&pixels, width, height).unwrap();
            for actual in [result, slice] {
                assert_eq!(actual.len(), expected.len());
                for (&got, &want) in actual.iter().zip(&expected) {
                    assert!(same(got, want), "{width}x{height} into {w}x{h} step {step}");
                }
            }
        }
    }
}

#[test]
fn gaussian_rejects_invalid_input_before_reading() {
    let kernel = Gaussian::new(1, 1, 1.0, 1, |_, _| true).unwrap();
    for (w, h) in [(0, 1), (1, 0), (usize::MAX, 2), (usize::MAX, 1)] {
        assert!(kernel.apply_rows(w, h, || -> fn(usize, &mut [Ink]) { panic!() }).is_none());
        assert!(kernel.apply_slice(&[], w, h).is_none());
    }
}

#[test]
fn color_cube_matches_the_plain_loop_bit_for_bit() {
    let dimensions = [2usize, 3, 16, 64];
    let special: [Ink; 8] = [
        [0.0, 0.0, 0.0, 1.0],
        [1.0, 1.0, 1.0, 1.0],
        [-0.5, 1.5, 0.5, 1.0],
        [f32::NAN, 0.25, 0.75, 1.0],
        [0.25, f32::INFINITY, 0.5, 1.0],
        [f32::NEG_INFINITY, 0.5, f32::NAN, 1.0],
        [f32::INFINITY, f32::NEG_INFINITY, 2.0, 1.0],
        [0.5, 0.5, 0.5, 0.5],
    ];
    for dimension in dimensions {
        let data = make_cube_data(dimension, dimension as u64 ^ 0x99);
        let cube = ColorCube::new(&data, dimension).unwrap();
        let mut rng = Rng { state: dimension as u64 ^ 0x777 };
        let mut inputs = special.to_vec();
        for _ in 0..500 {
            let x = ((rng.next() % 2001) as i64 - 500) as f32 / 1000.0;
            let y = ((rng.next() % 2001) as i64 - 500) as f32 / 1000.0;
            let z = ((rng.next() % 2001) as i64 - 500) as f32 / 1000.0;
            inputs.push([x, y, z, rng.unit()]);
        }
        for pixel in inputs {
            let expected = plain_cube_lookup(&cube, pixel);
            let result = cube.lookup(pixel);
            assert!(same(result, expected), "Cube mismatch dim {dimension} pixel {pixel:?}");
        }
    }
}

#[test]
fn story_blur_fits_the_filter_budget_before_cropping_large_photos() {
    for (width, height) in [(4096, 4096), (3000, 4000), (1440, 2560), (1025, 4096)] {
        for intensity in [4usize, 17, 30] {
            let sigma = (intensity * width) as f64 / 1080.0;
            let kernel = Gaussian::new(width, height, sigma, 1, |bytes, samples| {
                bytes <= 64 * 1024 * 1024 && samples <= 512 * 1024 * 1024
            })
            .unwrap();
            assert!((kernel.width() - 2 * kernel.border()) * kernel.step() >= width);
            assert!((kernel.height() - 2 * kernel.border()) * kernel.step() >= height);
        }
    }
}

#[test]
fn reduced_blur_does_not_alias_fine_stripes_in_either_direction() {
    let length = 61usize;
    let sigma = 3.8;
    let ramp: Vec<u8> = (0..length).map(|i| ((i * 113) % 256) as u8).collect();
    let kernel = Gaussian::new(length, length, sigma, 1, |bytes, _| bytes <= 32 * 1024).unwrap();
    assert_eq!(kernel.step(), 2);
    let stripe = |i: isize| ramp[i.clamp(0, length as isize - 1) as usize] as f32;
    let grid = kernel.apply(|x, y| [stripe(x), stripe(y), 0.0, 255.0]);
    let radius = (3.0 * sigma).ceil() as isize;
    for i in 0..length {
        let center = i / 2 + kernel.border();
        let neighbor = if i % 2 == 0 { center - 1 } else { center + 1 };
        let x = grid[center][0] * 0.75 + grid[neighbor][0] * 0.25;
        let y = grid[center * kernel.width()][1] * 0.75 + grid[neighbor * kernel.width()][1] * 0.25;
        let mut weighted = 0.0f64;
        let mut total = 0.0f64;
        for dx in -radius..=radius {
            let at = (i as isize + dx).clamp(0, length as isize - 1) as usize;
            let w = (-(dx * dx) as f64 / (2.0 * sigma * sigma)).exp();
            weighted += f64::from(ramp[at]) * w;
            total += w;
        }
        let expected = weighted / total;
        assert!((f64::from(x) - expected).abs() <= 2.0);
        assert!((f64::from(y) - expected).abs() <= 2.0);
    }
}

#[test]
fn blur_rejects_invalid_sigma_and_dimensions() {
    for sigma in [0.0, -1.0, 128.1, f64::NAN, f64::INFINITY, f64::MAX] {
        assert!(Gaussian::new(2, 3, sigma, 1, |_, _| true).is_none());
    }
    assert!(Gaussian::new(0, 3, 1.0, 1, |_, _| true).is_none());
    assert!(Gaussian::new(2, 0, 1.0, 1, |_, _| true).is_none());
    assert!(Gaussian::new(usize::MAX, 2, 1.0, 1, |_, _| true).is_none());
}

#[test]
fn vignette_shades_straight_color_around_the_center_of_the_extent() {
    let rect = Rect::new(-4.0, 7.0, 7.0, 5.0);
    let color = [0.25 * 0.5, 0.5 * 0.5, 0.75 * 0.5, 0.5];
    let render = |vignette: f64| -> Vec<u8> {
        let mut f = VignetteAndGrain::new(rect, vignette, 0.0).unwrap();
        let mut out = Vec::with_capacity(7 * 5 * 4);
        for row in 0..5 {
            let y = rect.max_y() - row as f64 - 0.5;
            for col in 0..7 {
                let x = rect.x + col as f64 + 0.5;
                out.extend_from_slice(&ink_to_rgba(f.apply(color, x, y)));
            }
        }
        out
    };
    let dark = render(1.0);
    let light = render(-1.0);
    assert_eq!(&dark[..4], &[9, 30, 61, 128]);
    assert_eq!(&light[..4], &[66, 98, 119, 128]);
    assert_eq!(&dark[2 * 7 * 4..2 * 7 * 4 + 4], &[21, 51, 85, 128]);
    for result in [&dark, &light] {
        assert_eq!(&result[(2 * 7 + 3) * 4..(2 * 7 + 3) * 4 + 4], &[32, 64, 96, 128]);
        assert_eq!(&result[result.len() - 4..], &result[..4]);
    }
}

#[test]
fn grain_of_a_row_matches_single_pixels() {
    let ink = [0.5f32, 0.4, 0.3, 1.0];
    let extent = Rect::new(-7.0, 5.0, 90.0, 40.0);
    let mut grain = VignetteAndGrain::new(extent, 0.0, 1.0).unwrap();
    let mut seen = std::collections::HashSet::new();
    for row in 0..40 {
        let mut line = vec![ink; 90];
        grain.apply_row(&mut line, extent.x, extent.y + row as f64 + 0.5);
        let mut col = row % 7;
        while col < 90 {
            let mut single = VignetteAndGrain::new(extent, 0.0, 1.0).unwrap();
            let got = single.apply(ink, extent.x + col as f64 + 0.5, extent.y + row as f64 + 0.5);
            assert!(same(line[col], got));
            seen.insert(line[col][0].to_bits());
            col += 7;
        }
    }
    assert!(seen.len() > 100);
    let mut enormous = VignetteAndGrain::new(Rect::new(0.0, 0.0, 1e30, 1e30), 0.0, 1.0).unwrap();
    assert!(same(enormous.apply(ink, 3e29, 7e29), ink));
}

#[test]
fn limited_colors_match_the_standard_library() {
    let mut state: u64 = 88_172_645_463_325_252;
    let mut next = || -> f32 {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        f32::from_bits((state >> 16) as u32)
    };
    let special = [
        f32::NAN,
        f32::INFINITY,
        f32::NEG_INFINITY,
        0.0,
        -0.0,
        1.0,
        1.0_f32.next_up(),
        -1.0,
        65_504.0,
        65_505.0,
        -65_505.0,
    ];
    let mut inks = Vec::new();
    for &a in &special {
        for &b in &special {
            inks.push([a, b, 0.5, a]);
        }
    }
    for _ in 0..5000 {
        inks.push([next(), next(), next(), next()]);
    }
    for (low, high) in [(0.0f32, 1.0f32), (-65_504.0, 65_504.0)] {
        for &ink in &inks {
            let result = limited(ink, low, high);
            for i in 0..4 {
                let expected = if ink[i] >= low { if ink[i] < high { ink[i] } else { high } } else { low };
                assert_eq!(result[i].to_bits(), expected.to_bits());
            }
        }
    }
}

#[test]
fn temperature_moves_the_white_point_and_keeps_alpha() {
    let pixels: [u8; 12] = [112, 112, 112, 255, 80, 56, 20, 128, 0, 0, 0, 0];
    for (target, expected, tol) in [
        (4200.0, [147u8, 107, 63, 255, 99, 53, 10, 128, 0, 0, 0, 0], 2),
        (8800.0, [98, 112, 143, 255, 72, 57, 27, 128, 0, 0, 0, 0], 2),
        (6500.0, pixels, 0),
    ] {
        let wb = WhiteBalance::new(6500.0, target).unwrap();
        let mut out = pixels.to_vec();
        assert!(wb.apply_rgba(&mut out, 3, 1, 12, false));
        for (i, (&got, &want)) in out.iter().zip(expected.iter()).enumerate() {
            if i % 4 == 3 {
                assert_eq!(got, pixels[i]);
            }
            assert!((i32::from(got) - i32::from(want)).abs() <= tol);
        }
    }
    assert!(WhiteBalance::new(f64::NAN, 4200.0).is_none());
    assert!(WhiteBalance::new(1666.0, 4200.0).is_none());
    assert!(WhiteBalance::new(6500.0, 25001.0).is_none());
}

#[test]
fn highlights_and_shadows_on_straight_colors() {
    let pixels: [u8; 12] = [24, 18, 9, 255, 203, 161, 95, 255, 80, 56, 20, 128];
    for (h, s, expected, tol) in [
        (0.7, 0.4, [43u8, 33, 18, 255, 197, 148, 77, 255, 79, 53, 16, 128], 4),
        (0.5, -0.5, [19, 13, 4, 255, 185, 134, 63, 255, 71, 45, 11, 128], 3),
    ] {
        let hs = HighlightsAndShadows::new(h, s).unwrap();
        let mut out = pixels.to_vec();
        assert!(hs.apply_rgba(&mut out, 3, 1, 12, false));
        for (i, (&got, &want)) in out.iter().zip(expected.iter()).enumerate() {
            if i % 4 == 3 {
                assert_eq!(got, pixels[i]);
            }
            assert!((i32::from(got) - i32::from(want)).abs() <= tol);
        }
    }
    assert!(HighlightsAndShadows::new(1.0, f64::INFINITY).is_none());
    assert!(HighlightsAndShadows::new(f64::NAN, 0.0).is_none());
}

#[test]
fn master_curve_uses_perceptual_knots_and_preserves_transparent_black() {
    let pixels: [u8; 16] = [0, 0, 0, 0, 0, 0, 0, 255, 42, 79, 135, 255, 61, 111, 88, 192];
    let curve = Curve::new(0.06, 0.17, 0.62, 0.92, 1.0);
    let expected_linear: [u8; 16] = [0, 0, 0, 0, 15, 15, 15, 255, 24, 66, 171, 255, 52, 143, 104, 192];
    let mut out = Vec::with_capacity(16);
    for px in pixels.chunks_exact(4) {
        let ink = rgba_to_ink(px[0], px[1], px[2], px[3]);
        if ink[3] == 0.0 {
            out.extend_from_slice(&[0, 0, 0, 0]);
        } else {
            let a = ink[3];
            let r = curve.value(ink[0] / a).clamp(0.0, 1.0) * a;
            let g = curve.value(ink[1] / a).clamp(0.0, 1.0) * a;
            let b = curve.value(ink[2] / a).clamp(0.0, 1.0) * a;
            out.extend_from_slice(&ink_to_rgba([r, g, b, a]));
        }
    }
    for (i, (&got, &want)) in out.iter().zip(expected_linear.iter()).enumerate() {
        assert!((i32::from(got) - i32::from(want)).abs() <= 1, "index {i}: {got} vs {want}");
    }
}
