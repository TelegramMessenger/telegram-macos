#![forbid(unsafe_code)]

use telegram_frame_pixels::{Color, Format, Frame};

const FORMATS: [Format; 3] = [Format::VideoRange, Format::FullRange, Format::VideoRangeAlpha];
const EDGES: [u8; 12] = [0, 1, 15, 16, 17, 127, 128, 129, 235, 240, 254, 255];

struct Random(u64);

impl Random {
    fn next(&mut self, bound: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        ((self.0 >> 24) % bound as u64) as usize
    }

    fn bytes(&mut self, count: usize) -> Vec<u8> {
        (0..count).map(|_| if self.next(4) == 0 { EDGES[self.next(12)] } else { self.next(256) as u8 }).collect()
    }
}

fn formula(format: Format, (width, height): (usize, usize), bytes: &[u8], matrix: i64, premultiplied: bool) -> Vec<u8> {
    let (red, blue, of_red, of_blue) = match matrix {
        2 => (1.5748, 1.8556, 0.2126, 0.0722),
        3 => (1.4746, 1.8814, 0.2627, 0.0593),
        _ => (1.402, 1.772, 0.299, 0.114),
    };
    let of_green = 1.0 - of_red - of_blue;
    let (light, tint, base) =
        if format == Format::FullRange { (1.0, 1.0, 0) } else { (255.0 / 219.0, 255.0 / 224.0, 16) };
    let fixed = |value: f64| (value * 65536.0).round() as i64;
    let byte = |value: i64| ((value + 32768) >> 16).clamp(0, 255);
    let (luma, rest) = bytes.split_at(width * height);
    let row = width.next_multiple_of(2);
    let (chroma, alpha) = rest.split_at(row * height.div_ceil(2));
    let pixel = |index: usize| {
        let (x, y) = (index % width, index / width);
        let luma = (i64::from(luma[index]) - base) * fixed(light);
        let pair = &chroma[y / 2 * row + x / 2 * 2..][..2];
        let (cb, cr) = (i64::from(pair[0]) - 128, i64::from(pair[1]) - 128);
        let green = cb * fixed(blue * of_blue / of_green * tint) + cr * fixed(red * of_red / of_green * tint);
        let color = [luma + cb * fixed(blue * tint), luma - green, luma + cr * fixed(red * tint)].map(byte);
        let alpha = alpha.get(index).map_or(255, |&alpha| i64::from(alpha));
        let [blue, green, red] = color.map(|value| match alpha {
            _ if format != Format::VideoRangeAlpha => value,
            _ if premultiplied => (value * alpha + 127) / 255,
            0 => 0,
            _ => ((value * 255 + alpha / 2) / alpha).min(255),
        });
        [blue, green, red, alpha].map(|value| value as u8)
    };
    (0..width * height).flat_map(pixel).collect()
}

fn check(format: Format, size: (usize, usize), bytes: &[u8], matrix: i64) {
    let color = Color { matrix, ..Color::default() };
    let frame = Frame::new(format, size.0, size.1, bytes, color).unwrap();
    for premultiplied in [true, false] {
        let expected = formula(format, size, bytes, matrix, premultiplied);
        assert!(*frame.bgra(premultiplied, 1) == expected, "{format:?} {size:?} matrix {matrix} {premultiplied}");
    }
}

#[test]
fn every_byte_of_every_picture_follows_the_formula() {
    let mut random = Random(0x9E37_79B9_7F4A_7C15);
    let mut cases = vec![(1, 1), (1, 2), (2, 1), (2, 2), (1, 7), (7, 1), (3, 3), (4, 5), (5, 4), (16, 9), (33, 17)];
    cases.extend([(641, 3), (3, 359)]);
    cases.extend((0..200).map(|_| (1 + random.next(40), 1 + random.next(40))));
    let mut cases: Vec<_> = cases.into_iter().map(|size| (size, None)).collect();
    cases.extend((0..=3).map(|matrix| ((257, 129), Some(matrix))));
    for (size, matrix) in cases {
        for format in FORMATS {
            let bytes = random.bytes(Frame::byte_count(format, size.0, size.1).unwrap());
            check(format, size, &bytes, matrix.unwrap_or_else(|| random.next(4) as i64));
        }
    }
}

#[test]
fn every_alpha_meets_every_color() {
    let (width, height) = (512, 256);
    let luma = (0..width * height).map(|index| (index % width / 2) as u8);
    let alpha = (0..width * height).map(|index| (index / width) as u8);
    let bytes: Vec<u8> = luma.chain(std::iter::repeat_n(128, width * height / 2)).chain(alpha).collect();
    check(Format::VideoRangeAlpha, (width, height), &bytes, 0);
}

#[test]
fn one_pixel_video_ranges_matrices_and_alpha() {
    use Format::{FullRange, VideoRange, VideoRangeAlpha};
    for (format, matrix, primaries, input, premultiplied, expected) in [
        (VideoRange, 1, 1, &[120, 100, 170][..], true, [65, 98, 188, 255]),
        (FullRange, 1, 1, &[120, 100, 170], true, [70, 100, 179, 255]),
        (VideoRange, 2, 1, &[120, 100, 170], true, [62, 105, 196, 255]),
        (VideoRange, 3, 3, &[67, 112, 184], true, [13, 0, 192, 255]),
        (VideoRangeAlpha, 1, 1, &[120, 100, 170, 100], true, [25, 38, 74, 100]),
        (VideoRangeAlpha, 1, 1, &[120, 100, 170, 100], false, [166, 250, 255, 100]),
    ] {
        let color = Color { matrix, primaries, transfer: 1 };
        let frame = Frame::new(format, 1, 1, input, color).unwrap();
        let mut pixel = [0; 4];
        assert!(frame.turned_bgra_into(telegram_frame_pixels::Turn::None, premultiplied, 1, &mut pixel));
        assert_eq!(pixel, expected);
    }
}

#[test]
fn alpha_plane_keeps_straight_and_premultiplied_values() {
    let bytes = [235, 235, 235, 235, 128, 128, 255, 128, 0, 64];
    let frame = Frame::new(Format::VideoRangeAlpha, 2, 2, &bytes, Color::default()).unwrap();
    assert_eq!(frame.bgra(true, 1).as_ref(), [255, 255, 255, 255, 128, 128, 128, 128, 0, 0, 0, 0, 64, 64, 64, 64]);
    assert_eq!(frame.bgra(false, 1).as_ref(), [255, 255, 255, 255, 255, 255, 255, 128, 0, 0, 0, 0, 255, 255, 255, 64]);
}
