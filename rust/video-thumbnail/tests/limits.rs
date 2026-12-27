use telegram_video_thumbnail::{Color, Format, Frame, Shown, Thumbnail, thumbnail};

const UPRIGHT: [f64; 4] = [1.0, 0.0, 0.0, 1.0];
const TURNED: [f64; 4] = [0.0, 1.0, -1.0, 0.0];

fn shrunk(width: usize, height: usize, luma: u8, matrix: [f64; 4], maximum: f64) -> Option<Thumbnail> {
    let mut bytes = vec![128; Format::FullRange.byte_count(width, height)?];
    bytes[..width * height].fill(luma);
    let frame = Frame::new(Format::FullRange, width, height, &bytes, Color::default())?;
    let shown = Shown { width, height, sample_aspect_ratio: 1.0, matrix: Some(matrix) };
    thumbnail(&frame, &shown, maximum, maximum)
}

#[test]
fn averages_stay_right_where_the_column_sums_grow_wider() {
    for side in [256, 257, 258, 259, 1024, 4096] {
        for matrix in [UPRIGHT, TURNED] {
            let picture = shrunk(side, side, 255, matrix, 1.0).expect("a thumbnail");
            assert_eq!(picture.bgra, [255, 255, 255, 255], "side {side}");
        }
    }
}

#[test]
fn refuses_what_has_no_thumbnail() {
    assert!(Frame::new(Format::VideoRange, 0, 1, &[], Color::default()).is_none());
    assert!(Frame::new(Format::VideoRange, 8193, 1, &vec![0; 8193 + 8194], Color::default()).is_none());
    assert!(Frame::new(Format::VideoRange, 2, 2, &[0; 5], Color::default()).is_none());
    let bytes = [0; 16];
    let bgra = Frame::new(Format::Bgra, 2, 2, &bytes, Color::default()).expect("a frame");
    let shown = Shown { width: 2, height: 2, sample_aspect_ratio: 1.0, matrix: Some(UPRIGHT) };
    assert!(thumbnail(&bgra, &shown, 2.0, 2.0).is_none());
    let video = Frame::new(Format::VideoRange, 2, 2, &bytes[..6], Color::default()).expect("a frame");
    for matrix in [None, Some([0.0; 4]), Some([1.0, 1.0, 1.0, 1.0]), Some([f64::NAN, 0.0, 0.0, 1.0])] {
        assert!(thumbnail(&video, &Shown { matrix, ..shown }, 2.0, 2.0).is_none());
    }
    for maximum in [0.0, -1.0, f64::NAN, f64::INFINITY] {
        assert!(thumbnail(&video, &shown, maximum, 2.0).is_none());
    }
    let huge = Shown { matrix: Some([32768.0, 0.0, 0.0, 32768.0]), ..shown };
    assert!(thumbnail(&video, &huge, 1e9, 1e9).is_none());
}

#[test]
fn half_size_keeps_the_last_pixel_and_uses_the_displayed_row_order() {
    let mut bytes = vec![0, 1, 100, 101, 254, 255, 0, 1, 100, 101, 254, 255];
    bytes.extend([42; 12]);
    bytes.extend([128; 12]);
    let frame = Frame::new(Format::FullRange, 6, 4, &bytes, Color::default()).unwrap();
    let shown = Shown { width: 6, height: 4, sample_aspect_ratio: 1.0, matrix: Some([1.0, 0.0, 0.0, -1.0]) };
    let picture = thumbnail(&frame, &shown, 3.0, 2.0).unwrap();
    assert_eq!((picture.width, picture.height), (3, 2));
    assert_eq!(picture.bgra, [42, 42, 42, 1, 101, 255].map(|y| [y, y, y, 255]).as_flattened());
}

#[test]
fn every_pixel_is_the_mean_of_its_square_in_all_directions() {
    const COLUMNS: usize = 45;
    const ROWS: usize = 36;
    let place = |direction: usize, x: usize, y: usize| match direction {
        0 => (x, y),
        1 => (y, ROWS - 1 - x),
        2 => (COLUMNS - 1 - y, x),
        _ => (COLUMNS - 1 - x, y),
    };
    for side in 1..=20 {
        let (width, height) = (COLUMNS * side, ROWS * side);
        let mut bytes: Vec<u8> =
            (0..width * height).map(|at| (at as u32).wrapping_mul(2_654_435_761).to_be_bytes()[0]).collect();
        let mean = |(x, y): (usize, usize)| {
            let rows = bytes.chunks(width).skip(y * side).take(side);
            let sum: usize = rows.flat_map(|row| &row[x * side..][..side]).map(|&byte| usize::from(byte)).sum();
            ((sum + side * side / 2) / (side * side)) as u8
        };
        let means: Vec<u8> = (0..COLUMNS * ROWS).map(|at| mean((at % COLUMNS, at / COLUMNS))).collect();
        bytes.resize(Format::FullRange.byte_count(width, height).unwrap(), 128);
        let frame = Frame::new(Format::FullRange, width, height, &bytes, Color::default()).unwrap();
        let matrices = [UPRIGHT, TURNED, [0.0, -1.0, 1.0, 0.0], [-1.0, 0.0, 0.0, 1.0]];
        for (direction, matrix) in matrices.into_iter().enumerate() {
            let shown = Shown { width, height, sample_aspect_ratio: 1.0, matrix: Some(matrix) };
            let picture = thumbnail(&frame, &shown, COLUMNS as f64, COLUMNS as f64).unwrap();
            assert_eq!(picture.width * picture.height, COLUMNS * ROWS);
            for (at, pixel) in picture.bgra.as_chunks::<4>().0.iter().enumerate() {
                let (x, y) = place(direction, at % picture.width, at / picture.width);
                let gray = means[y * COLUMNS + x];
                assert_eq!(*pixel, [gray, gray, gray, 255], "{side} {matrix:?} {at}");
            }
        }
    }
}
