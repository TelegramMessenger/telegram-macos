#![forbid(unsafe_code)]

use telegram_picture_filters::{averaged, averaged_strided};

fn naive(pixels: &[u8], source: (usize, usize), target: (usize, usize), rounded: bool) -> Vec<u8> {
    let span = |index: usize, count: usize, length: usize| {
        let start = index * length / count;
        let end = ((index + 1) * length / count).max(start + 1);
        start..end
    };
    let mut out = Vec::with_capacity(target.0 * target.1 * 4);
    for y in 0..target.1 {
        let rows = span(y, target.1, source.1);
        for x in 0..target.0 {
            let cols = span(x, target.0, source.0);
            let size = rows.len() * cols.len();
            for ch in 0..4 {
                let mut sum = 0usize;
                for sy in rows.clone() {
                    for sx in cols.clone() {
                        sum += usize::from(pixels[(sy * source.0 + sx) * 4 + ch]);
                    }
                }
                let round_add = if rounded { size / 2 } else { 0 };
                out.push(((sum + round_add) / size) as u8);
            }
        }
    }
    out
}

fn check(pixels: &[u8], source: (usize, usize), target: (usize, usize)) {
    for rounded in [false, true] {
        assert_eq!(
            averaged(pixels, source, target, rounded).unwrap(),
            naive(pixels, source, target, rounded),
            "{source:?} -> {target:?} rounded={rounded}"
        );
    }
}

#[test]
fn every_pixel_is_the_average_of_its_cell() {
    let mut seed: u32 = 7;
    let mut next = |limit: usize| -> usize {
        seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        ((seed >> 8) as usize) % limit
    };
    for round in 0..60 {
        let source = (1 + next(40), 1 + next(40));
        let target = (1 + next(50), 1 + next(50));
        let pixels: Vec<u8> = (0..source.0 * source.1 * 4)
            .map(|_| if round % 3 == 0 { (next(2) * 255) as u8 } else { next(256) as u8 })
            .collect();
        check(&pixels, source, target);
    }
}

#[test]
fn sums_next_to_a_whole_step_keep_their_step() {
    for size in 1..=300 {
        let sums = [1, size - 1, 254 * size + size - 1, 127 * size + size / 2];
        let mut pixels = Vec::with_capacity(size * 4);
        for index in 0..size {
            for &sum in &sums {
                pixels.push((sum / size + usize::from(index < sum % size)) as u8);
            }
        }
        check(&pixels, (size, 1), (1, 1));
        check(&pixels, (1, size), (1, 1));
    }
}

#[test]
fn tall_and_wide_cells_do_not_overflow() {
    for source in [(1, 257), (1, 258), (3, 771), (700, 2), (90, 300)] {
        let pixels = vec![255u8; source.0 * source.1 * 4];
        check(&pixels, source, (1, 1));
        check(&pixels, source, (1, 3));
    }
}

#[test]
fn images_of_other_sizes_use_the_average_of_their_cells() {
    let bytes: Vec<u8> = (0..9 * 7 * 4).map(|i| ((i * 37) % 256) as u8).collect();
    for target in [(4, 3), (1, 1), (9, 2), (20, 15)] {
        assert_eq!(averaged(&bytes, (9, 7), target, false).unwrap(), naive(&bytes, (9, 7), target, false));
    }
}

#[test]
fn invalid_dimensions_and_overflows_return_none() {
    assert!(averaged(&[0; 4], (0, 1), (1, 1), false).is_none());
    assert!(averaged(&[0; 4], (1, 0), (1, 1), false).is_none());
    assert!(averaged(&[0; 4], (1, 1), (0, 1), false).is_none());
    assert!(averaged(&[0; 4], (1, 1), (1, 0), false).is_none());
    assert!(averaged(&[0; 3], (1, 1), (1, 1), false).is_none());
    assert!(averaged(&[0; 4], (usize::MAX, 2), (1, 1), false).is_none());
    assert!(averaged_strided(&[0; 8], (2, 1), 4, (1, 1), 4, false).is_none());
    assert!(averaged_strided(&[0; 8], (1, 1), 8, (1, 1), 2, false).is_none());
}

#[test]
fn padded_rows_keep_each_cell_and_leave_padding_alone() {
    let source = (9, 9);
    let pixels: Vec<u8> = (0..324).map(|i| (i * 73) as u8).collect();
    let mut padded = Vec::new();
    for row in pixels.as_chunks::<36>().0 {
        padded.extend_from_slice(row);
        padded.extend([255; 5]);
    }
    for target in [(3, 3), (14, 11)] {
        let stride = target.0 * 4 + 7;
        for rounded in [false, true] {
            let mut output = vec![99; stride * target.1];
            assert!(telegram_picture_filters::averaged_into(&padded, source, 41, &mut output, target, stride, rounded));
            let expected = naive(&pixels, source, target, rounded);
            for (row, active) in output.chunks_exact(stride).zip(expected.chunks_exact(target.0 * 4)) {
                assert_eq!(&row[..active.len()], active);
                assert_eq!(&row[active.len()..], &[99; 7]);
            }
        }
    }
}
