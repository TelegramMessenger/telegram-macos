use telegram_image_blur::Plan;

#[test]
fn the_edge_pixels_are_repeated() {
    let mut row = [0, 0, 0, 0, 30, 30, 30, 30, 90, 90, 90, 90];
    assert!(Plan::new(3.0, 1).is_some_and(|plan| plan.apply(&mut row, 3, 1, 12)));
    assert_eq!(row, [10, 10, 10, 10, 40, 40, 40, 40, 70, 70, 70, 70]);
}

#[test]
fn a_pass_rounds_once_for_both_directions() {
    let mut picture = [1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    assert!(Plan::new(3.0, 1).is_some_and(|plan| plan.apply(&mut picture, 2, 2, 8)));
    assert_eq!(picture, [0; 16]);
}

#[test]
fn a_large_picture_split_between_threads_equals_a_direct_convolution() {
    let (width, height, half, row) = (1095usize, 700usize, 7usize, 4383usize);
    let source: Vec<u8> = (0..row * height + 5).map(|index| (index * 73 + index / 11) as u8).collect();
    let mut pixels = source.clone();
    assert!(Plan::new(15.0, 1).is_some_and(|plan| plan.apply(&mut pixels, width, height, row)));
    for y in (0..height).step_by(3) {
        for x in [0, 1, 7, 8, 500, 1086, 1087, 1088, 1094] {
            let mut sums = [0u32; 4];
            for line in y as isize - half as isize..=(y + half) as isize {
                let line = line.clamp(0, height as isize - 1) as usize * row;
                for column in x as isize - half as isize..=(x + half) as isize {
                    let at = line + column.clamp(0, width as isize - 1) as usize * 4;
                    sums.iter_mut().zip(&source[at..]).for_each(|(sum, &byte)| *sum += u32::from(byte));
                }
            }
            assert_eq!(pixels[y * row + x * 4..][..4], sums.map(|sum| ((sum + 112) / 225) as u8), "{x} {y}");
        }
        assert_eq!(pixels[y * row + width * 4..][..3], source[y * row + width * 4..][..3]);
    }
    assert_eq!(pixels[row * height..], source[row * height..]);
}

#[test]
fn radii_and_sizes_that_swift_refuses_are_refused() {
    for radius in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, 4_294_967_296.0] {
        assert_eq!(Plan::new(radius, 1), None);
    }
    assert_eq!(Plan::new(0.0, -1), None);
    let plan = |radius| Plan::new(radius, 1).map(|plan| (plan.box_size(), plan.is_identity()));
    assert_eq!(plan(-3.0), Some((1, true)));
    assert_eq!(plan(1.9), Some((1, true)));
    assert_eq!(plan(7.9), Some((7, false)));
    assert_eq!(plan(8.9), Some((9, false)));
    assert_eq!(plan(70.9), Some((71, false)));
    let mut pixels = [9; 16];
    let huge = Plan::new(268_435_457.0, 1).expect("a plan");
    assert!(!huge.apply(&mut pixels, 2, 2, 8));
    for (width, height, row) in [(0, 2, 8), (2, 0, 8), (3, 2, 8), (2, 3, 8), (0, 0, 0), (1, 1, 0)] {
        assert!(!Plan::new(3.0, 1).expect("a plan").apply(&mut pixels, width, height, row));
    }
    assert_eq!(pixels, [9; 16]);
}

#[test]
fn short_rows_and_partial_blocks_match_a_direct_average() {
    for width in [1usize, 6, 7, 8, 14, 15, 16, 31, 32, 33, 46, 47, 48, 63, 64, 65, 79, 80] {
        let row = width * 4 + 3;
        let source: Vec<u8> = (0..row).map(|i| (i * 73 + i / 11) as u8).collect();
        let mut pixels = source.clone();
        assert!(Plan::new(15.0, 1).unwrap().apply(&mut pixels, width, 1, row));
        for x in 0..width {
            for channel in 0..4 {
                let sum: u32 = (x..x + 15)
                    .map(|column| column.saturating_sub(7).min(width - 1))
                    .map(|column| u32::from(source[column * 4 + channel]))
                    .sum();
                assert_eq!(pixels[x * 4 + channel], ((sum + 7) / 15) as u8, "{width} {x} {channel}");
            }
        }
        assert_eq!(pixels[width * 4..], source[width * 4..]);
    }
}

fn reference(pixels: &[u8], w: usize, h: usize, row: usize, size: usize) -> Vec<u8> {
    let half = size / 2;
    let mut sums = vec![0u64; row * h];
    for y in 0..h {
        for x in 0..w * 4 {
            sums[y * row + x] =
                (y..y + size).map(|i| u64::from(pixels[i.saturating_sub(half).min(h - 1) * row + x])).sum();
        }
    }
    let mut output = pixels.to_vec();
    let area = (size * size) as u64;
    for y in 0..h {
        for x in 0..w {
            for channel in 0..4 {
                let sum: u64 =
                    (x..x + size).map(|i| sums[y * row + i.saturating_sub(half).min(w - 1) * 4 + channel]).sum();
                output[y * row + x * 4 + channel] = ((sum + area / 2) / area) as u8;
            }
        }
    }
    output
}

#[test]
fn repeated_passes_preserve_row_padding_and_match_edge_extension() {
    for (w, h) in [(1, 1), (1, 4), (7, 2), (6, 9), (19, 17), (1, 13), (13, 1), (2, 2), (17, 19), (70, 9), (9, 70)] {
        for padding in [0, 3, 4, 8] {
            let row = w * 4 + padding;
            let len = row * h + if padding == 3 { 5 } else { 0 };
            let source: Vec<_> = (0..len).map(|i| ((i * 97 + (i >> 3)) ^ 0x5a) as u8).collect();
            for size in [1, 3, 5, 15, 63, 65, 255, 257, 1023, 1025] {
                let plan = Plan::new(size as f64, 1).unwrap();
                let mut pixels = source.clone();
                for _ in 0..if size <= 15 { 3 } else { 1 } {
                    let expected = reference(&pixels, w, h, row, size);
                    assert!(plan.apply(&mut pixels, w, h, row));
                    assert_eq!(pixels, expected, "{w}x{h}, padding {padding}, box {size}");
                }
            }
        }
    }
    let mut pixel = [0, 1, 2, 255];
    assert!(Plan::new(1_000_001., 1).unwrap().apply(&mut pixel, 1, 1, 4));
    assert_eq!(pixel, [0, 1, 2, 255]);
    assert!(!Plan::new(3., 1).unwrap().apply(&mut pixel, usize::MAX, 1, 4));
}

#[test]
fn multi_pass_plans_match_repeated_reference_passes() {
    for (w, h, padding, trailing) in [(130, 19, 0, 0), (19, 17, 4, 0), (17, 13, 3, 5), (4, 3, 0, 0)] {
        let row = w * 4 + padding;
        let source: Vec<u8> = (0..row * h + trailing).map(|i| (i * 131 + i / 7) as u8).collect();
        for size in [3, 15, 63, 65, 255, 1025] {
            let mut expected = source.clone();
            for iterations in 1..=3 {
                expected = reference(&expected, w, h, row, size);
                let mut pixels = source.clone();
                assert!(Plan::new(size as f64, iterations).unwrap().apply(&mut pixels, w, h, row));
                assert_eq!(pixels, expected, "{w}x{h}, padding {padding}, box {size}, iterations {iterations}");
            }
        }
    }
}

#[test]
fn one_pass_with_box_size_15() {
    let plan = Plan::new(15.0, 1).unwrap();
    let mut pixels = [0, 17, 120, 255, 255, 31, 43, 9, 213, 74];
    assert_eq!(plan.box_size(), 15);
    assert!(!plan.is_identity());
    assert!(plan.apply(&mut pixels, 2, 1, 10));
    assert_eq!(pixels, [119, 24, 84, 140, 136, 24, 79, 124, 213, 74]);
}

#[test]
fn three_passes_with_radius_70_round_each_pass() {
    let plan = Plan::new(70.0, 3).unwrap();
    let mut pixels = [
        5, 17, 120, 255, 225, 31, 43, 9, 98, 255, 9, 223, 201, 200, 220, 10, 189, 182, 77, 190, 67, 186, 0, 67, 140, 53,
    ];
    assert_eq!(plan.box_size(), 71);
    assert!(!plan.is_identity());
    assert!(plan.apply(&mut pixels, 3, 2, 13));
    assert_eq!(
        pixels,
        [
            123, 122, 53, 200, 123, 122, 53, 200, 123, 122, 52, 199, 201, 123, 122, 53, 200, 123, 122, 52, 199, 123,
            122, 52, 199, 53,
        ]
    );
}

#[test]
fn identity_preserves_pixels_and_padding() {
    let source = [0, 17, 120, 255, 255, 31, 43, 9, 213];
    for (radius, iterations) in [(-2.0, 3), (0.0, 3), (0.9, 3), (1.0, 3), (70.0, 0)] {
        let plan = Plan::new(radius, iterations).unwrap();
        let mut pixels = source;
        assert!(plan.is_identity());
        assert!(plan.apply(&mut pixels, 2, 1, 9));
        assert_eq!(pixels, source);
    }
}
