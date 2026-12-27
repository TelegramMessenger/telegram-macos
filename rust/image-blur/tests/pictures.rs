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
    for radius in [f64::NAN, f64::INFINITY, 4_294_967_296.0] {
        assert_eq!(Plan::new(radius, 1), None);
    }
    assert_eq!(Plan::new(0.0, -1), None);
    let plan = |radius| Plan::new(radius, 1).map(|plan| (plan.box_size(), plan.is_identity()));
    assert_eq!(plan(-3.0), Some((1, true)));
    assert_eq!(plan(1.9), Some((1, true)));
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
