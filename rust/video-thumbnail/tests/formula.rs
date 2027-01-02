#![forbid(unsafe_code)]

use telegram_frame_pixels as pixels;
use telegram_video_thumbnail::{Color, Format, Frame, Shown, thumbnail};

const STRAIGHT_AND_TURNED: [[f64; 4]; 12] = [
    [1.0, 0.0, 0.0, 1.0],
    [0.0, 1.0, -1.0, 0.0],
    [-1.0, 0.0, 0.0, -1.0],
    [0.0, -1.0, 1.0, 0.0],
    [-1.0, 0.0, 0.0, 1.0],
    [1.0, 0.0, 0.0, -1.0],
    [0.0, 1.0, 1.0, 0.0],
    [0.0, -1.0, -1.0, 0.0],
    [0.5, 0.0, 0.0, 2.0],
    [0.0, -3.0, 0.25, 0.0],
    [-32768.0, 0.0, 0.0, 0.000001],
    [0.0, 0.000001, -32768.0, 0.0],
];
const HALF: f64 = std::f64::consts::FRAC_1_SQRT_2;
const SLANTED: [[f64; 4]; 4] =
    [[HALF, HALF, -HALF, HALF], [1.0, 0.25, 0.0, 1.0], [1.0, 0.0, -0.5, 1.0], [0.0, 1.0, -1.0, 0.0001]];

struct Random(u64);

impl Random {
    fn next(&mut self, bound: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        ((self.0 >> 24) % bound as u64) as usize
    }
}

struct Expected {
    source: (f64, f64),
    size: (usize, usize),
    planes: Vec<u8>,
}

fn fit(source: (f64, f64), maximum: (f64, f64)) -> (usize, usize) {
    let size = if maximum.0 >= source.0 && maximum.1 >= source.1 {
        source
    } else if source.0 / maximum.0 >= source.1 / maximum.1 {
        let width = source.0.min(maximum.0).trunc().max(1.0);
        (width, width / f64::from((source.0 / source.1) as f32))
    } else {
        let height = source.1.min(maximum.1).trunc().max(1.0);
        (height / f64::from((source.1 / source.0) as f32), height)
    };
    (size.0.max(1.0) as usize, size.1.max(1.0) as usize)
}

fn formula(alpha: bool, stored: (usize, usize), bytes: &[u8], shown: &Shown, maximum: (f64, f64)) -> Option<Expected> {
    let [a, b, c, d] = shown.matrix?;
    let width = shown.width as f64 * shown.sample_aspect_ratio;
    let (a, b, c, d) = (a * width, b * width, c * shown.height as f64, d * shown.height as f64);
    let (left, top) = (a.min(0.0) + c.min(0.0), b.min(0.0) + d.min(0.0));
    let determinant = a * d - b * c;
    let source = (a.abs() + c.abs(), b.abs() + d.abs());
    let valid = |side: f64| side > 0.0 && side <= 131_072.0;
    if determinant == 0.0 || !valid(source.0) || !valid(source.1) {
        return None;
    }
    let size = fit(source, maximum);
    let mut planes = Vec::new();
    let mut rest = bytes;
    for (halves, element) in [(1, 1), (2, 2), (1, 1)].into_iter().take(if alpha { 3 } else { 2 }) {
        let [width, height, columns, rows] = [stored.0, stored.1, size.0, size.1].map(|side| side.div_ceil(halves));
        let (plane, next) = rest.split_at(width * height * element);
        let grid = (((width * height) as f64 / (columns * rows) as f64).sqrt().round() as usize).max(1);
        for (row, column) in (0..rows).flat_map(|row| (0..columns).map(move |column| (row, column))) {
            let (mut sums, mut count) = ([0; 2], 0);
            for sample in 0..grid * grid {
                let part = |index: usize| (index as f64 + 0.5) / grid as f64;
                let x = left + (column as f64 + part(sample % grid)) * source.0 / columns as f64;
                let y = top + (row as f64 + part(sample / grid)) * source.1 / rows as f64;
                let (u, v) = ((d * x - c * y) / determinant, (a * y - b * x) / determinant);
                if (0.0..1.0).contains(&u) && (0.0..1.0).contains(&v) {
                    let line = ((v * height as f64) as usize).min(height - 1);
                    let place = ((u * width as f64) as usize).min(width - 1);
                    for (sum, value) in sums.iter_mut().zip(&plane[(line * width + place) * element..][..element]) {
                        *sum += usize::from(*value);
                    }
                    count += 1;
                }
            }
            let empty = if element == 2 { 128 } else { 0 };
            planes
                .extend(sums[..element].iter().map(|sum| (sum + count / 2).checked_div(count).unwrap_or(empty) as u8));
        }
        rest = next;
    }
    Some(Expected { source, size, planes })
}

fn check(random: &mut Random, format: usize, stored: (usize, usize), shown: Shown, maximum: (usize, usize)) {
    let (format, plain) = [
        (Format::VideoRange, pixels::Format::VideoRange),
        (Format::FullRange, pixels::Format::FullRange),
        (Format::VideoRangeAlpha, pixels::Format::VideoRangeAlpha),
    ][format];
    let bytes: Vec<u8> = (0..format.byte_count(stored.0, stored.1).unwrap()).map(|_| random.next(256) as u8).collect();
    let matrix = random.next(4) as i64;
    let frame = Frame::new(format, stored.0, stored.1, &bytes, Color { matrix, ..Color::default() }).unwrap();
    let maximum = (maximum.0 as f64, maximum.1 as f64);
    let picture = thumbnail(&frame, &shown, maximum.0, maximum.1);
    let context = format!("{format:?} {stored:?} {shown:?} {maximum:?}");
    let Some(expected) = formula(format == Format::VideoRangeAlpha, stored, &bytes, &shown, maximum) else {
        return assert!(picture.is_none(), "{context}");
    };
    let picture = picture.expect(&context);
    let color = pixels::Color { matrix, ..Default::default() };
    let whole = pixels::Frame::new(plain, expected.size.0, expected.size.1, &expected.planes, color).unwrap();
    assert_eq!((picture.width, picture.height), expected.size, "{context}");
    assert_eq!((picture.source_width, picture.source_height), expected.source, "{context}");
    assert!(picture.bgra == *whole.bgra(true, 1), "{context}");
}

#[test]
fn every_byte_follows_the_formula_for_all_turns_mirrors_and_shapes() {
    let aspects = [1.0, 4.0 / 3.0, 0.5, 64.0 / 45.0, 8.0 / 9.0, 2.39, 0.01, 100.0];
    let mut random = Random(0x2545_F491_4F6C_DD1D);
    for matrix in STRAIGHT_AND_TURNED.into_iter().chain(SLANTED) {
        for _ in 0..300 {
            let mut side = |bound| 1 + random.next(bound);
            let (stored, other, maximum) = ((side(48), side(48)), (side(48), side(48)), (side(40), side(40)));
            let (width, height) = if random.next(3) == 0 { other } else { stored };
            let sample_aspect_ratio =
                if random.next(2) == 0 { aspects[random.next(8)] } else { (1 + random.next(4000)) as f64 / 1000.0 };
            let shown = Shown { width, height, sample_aspect_ratio, matrix: Some(matrix) };
            let format = random.next(3);
            check(&mut random, format, stored, shown, maximum);
        }
    }
}

#[test]
fn film_sizes_keep_their_bytes() {
    let mut random = Random(0x2545_F491_4F6C_DD1D);
    for matrix in STRAIGHT_AND_TURNED[..4].iter().copied().map(Some) {
        let shown = Shown { width: 641, height: 359, sample_aspect_ratio: 1.0, matrix };
        check(&mut random, 0, (641, 359), shown, (90, 90));
        let shown = Shown { width: 320, height: 240, sample_aspect_ratio: 4.0 / 3.0, matrix };
        check(&mut random, 2, (320, 240), shown, (100, 60));
    }
}

#[test]
fn alpha_thumbnail_turns_and_preserves_pixels_and_size() {
    let format = Format::VideoRangeAlpha;
    let bytes: Vec<_> = (0..format.byte_count(6, 4).unwrap()).map(|i| (i * 37 % 256) as u8).collect();
    let frame = Frame::new(format, 6, 4, &bytes, Color { matrix: 2, primaries: 1, transfer: 1 }).unwrap();
    let color = pixels::Color { matrix: 2, primaries: 1, transfer: 1 };
    let source = pixels::Frame::new(pixels::Format::VideoRangeAlpha, 6, 4, &bytes, color).unwrap();
    for (turns, &matrix) in STRAIGHT_AND_TURNED[..4].iter().enumerate() {
        let shown = Shown { width: 3, height: 4, sample_aspect_ratio: 2.0, matrix: Some(matrix) };
        let picture = thumbnail(&frame, &shown, 6.0, 6.0).unwrap();
        let mut expected = [0; 6 * 4 * 4];
        assert!(source.turned_bgra_into(pixels::Turn::from_quarters(turns as i64), true, 1, &mut expected));
        assert_eq!(picture.bgra, expected, "turns {turns}");
        let (width, height) = if turns % 2 == 0 { (6, 4) } else { (4, 6) };
        assert_eq!((picture.source_width, picture.source_height), (width as f64, height as f64));
        let small = thumbnail(&frame, &shown, 3.0, 3.0).unwrap();
        assert_eq!((small.width, small.height), (width / 2, height / 2));
    }
}
