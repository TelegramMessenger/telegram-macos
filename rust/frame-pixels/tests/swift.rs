use std::borrow::Cow;
use telegram_frame_pixels::{Color, Format, Frame, Turn};

const RECORDED: &str = include_str!("swift.txt");
const RECORDED_COLORS: usize = 10;
const RECORDED_TURNS: &str = include_str!("turned.txt");
const LARGE: [(usize, usize); 3] = [(1920, 1080), (1025, 1031), (513, 2049)];
const FORMATS: [Format; 3] = [Format::VideoRange, Format::FullRange, Format::VideoRangeAlpha];
const COLORS: [(i64, i64, i64); 4] = [(1, 1, 1), (2, 3, 1), (3, 3, 3), (1, 3, 4)];
const SIDE: usize = 4096;
const SPREAD: u64 = 0x9E37_79B9_7F4A_7C15;

struct Random(u64);

impl Random {
    fn next(&mut self, bound: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        ((self.0 >> 24) % bound as u64) as usize
    }

    fn color(&mut self) -> i64 {
        [0, 1, 2, 3, 4, 5, -1, i64::MAX, i64::MIN + 3][self.next(9)]
    }

    fn bytes(&mut self, count: usize) -> Vec<u8> {
        let is_flat = self.next(3) == 0;
        (0..count)
            .map(|_| {
                if is_flat || self.next(4) == 0 {
                    [0, 1, 15, 16, 17, 127, 128, 129, 235, 240, 254, 255][self.next(12)]
                } else {
                    self.next(256) as u8
                }
            })
            .collect()
    }
}

fn hash(bytes: &[u8]) -> u64 {
    let (words, rest) = bytes.as_chunks();
    let mut state: u64 = 0xcbf2_9ce4_8422_2325;
    for word in words {
        state = (state ^ u64::from_le_bytes(*word)).wrapping_mul(0x100_0000_01b3);
        state ^= state >> 29;
    }
    for byte in rest {
        state = (state ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3);
    }
    state ^ state >> 32
}

fn recorded() -> impl Iterator<Item = u64> {
    RECORDED.lines().map(|line| line.parse().unwrap())
}

fn every_color(format: Format) -> Vec<u8> {
    let mut bytes = vec![0; Frame::byte_count(format, SIDE, SIDE).unwrap()];
    let (luma, rest) = bytes.split_at_mut(SIDE * SIDE);
    let (chroma, alpha) = rest.split_at_mut(SIDE * SIDE / 2);
    for (index, value) in luma.iter_mut().enumerate() {
        let (row, column) = (index / SIDE, index % SIDE);
        let cell = row / 2 * (SIDE / 2) + column / 2;
        *value = (cell % 64 * 4 + row % 2 * 2 + column % 2) as u8;
    }
    for (cell, pair) in chroma.as_chunks_mut::<2>().0.iter_mut().enumerate() {
        *pair = [(cell >> 6) as u8, (cell >> 14) as u8];
    }
    for (index, value) in alpha.iter_mut().enumerate() {
        *value = ((index as u64).wrapping_mul(SPREAD) >> 40) as u8;
    }
    bytes
}

fn compare_every_color(format: Format, colors: &[(i64, i64, i64)], first_answer: usize) {
    let bytes = every_color(format);
    let mut answers = recorded().skip(first_answer);
    for &(matrix, primaries, transfer) in colors {
        let color = Color { matrix, primaries, transfer };
        let frame = Frame::new(format, SIDE, SIDE, &bytes, color).unwrap();
        assert_eq!(Some(hash(&frame.bgra(true, 8))), answers.next(), "{format:?} {color:?}");
        if format == Format::VideoRangeAlpha {
            assert_eq!(Some(hash(&frame.bgra(false, 8))), answers.next(), "{format:?} {color:?}");
        }
    }
}

#[test]
fn every_color_of_the_video_range_has_the_pixel_of_swift() {
    compare_every_color(Format::VideoRange, &COLORS, 0);
}

#[test]
fn every_color_of_the_full_range_has_the_pixel_of_swift() {
    compare_every_color(Format::FullRange, &COLORS, 4);
}

#[test]
fn every_transparent_color_has_the_pixel_of_swift() {
    compare_every_color(Format::VideoRangeAlpha, &COLORS[..1], 8);
}

#[test]
fn frames_of_every_size_have_the_pixels_of_swift() {
    for (seed, answer) in (1..).zip(recorded().skip(RECORDED_COLORS)) {
        let mut random = Random(SPREAD.wrapping_mul(seed));
        let format = FORMATS[random.next(3)];
        let most = [3, 40, 40, 150][random.next(4)];
        let (width, height) = (1 + random.next(most), 1 + random.next(most));
        let matrix = random.color();
        let primaries = if seed % 2 == 0 { 3 } else { random.color() };
        let color = Color { matrix, primaries, transfer: random.color() };
        let bytes = random.bytes(Frame::byte_count(format, width, height).unwrap());
        let frame = Frame::new(format, width, height, &bytes, color).unwrap();
        let pixels = hash(&frame.bgra(true, 1)) ^ hash(&frame.bgra(false, 1)).wrapping_mul(3);
        assert_eq!(pixels, answer, "{seed} {format:?} {width}x{height} {color:?}");
    }
}

#[test]
fn runs_of_equal_alpha_have_the_pixels_of_the_formula() {
    let mut random = Random(SPREAD);
    for width in (1..70).chain([511, 512, 513, 529, 1040]) {
        let height = 1 + random.next(4);
        let count = Frame::byte_count(Format::VideoRangeAlpha, width, height).unwrap();
        let mut bytes: Vec<u8> = (0..count).map(|_| random.next(256) as u8).collect();
        let mut alphas = &mut bytes[count - width * height..];
        while !alphas.is_empty() {
            let run = alphas.len().min(1 + random.next(120));
            let alpha = [0, 255, random.next(256) as u8][random.next(3)];
            let (part, rest) = alphas.split_at_mut(run);
            part.fill(alpha);
            alphas = rest;
        }
        let (planes, alphas) = bytes.split_at(count - width * height);
        let opaque = Frame::new(Format::VideoRange, width, height, planes, Color::default()).unwrap().bgra(true, 1);
        let frame = Frame::new(Format::VideoRangeAlpha, width, height, &bytes, Color::default()).unwrap();
        for premultiplied in [true, false] {
            let expected: Vec<u8> = opaque
                .as_chunks::<4>()
                .0
                .iter()
                .zip(alphas)
                .flat_map(|(&[blue, green, red, _], &alpha)| {
                    let whole = u32::from(alpha);
                    let part = |value: u8| {
                        let value = u32::from(value);
                        if premultiplied {
                            (value * whole + 127) / 255
                        } else {
                            (value * 255 + whole / 2).checked_div(whole).unwrap_or(0).min(255)
                        }
                    };
                    [part(blue) as u8, part(green) as u8, part(red) as u8, alpha]
                })
                .collect();
            assert!(frame.bgra(premultiplied, 1) == expected, "{width}x{height} {premultiplied}");
        }
    }
}

#[test]
fn turned_frames_of_every_size_have_the_pixels_of_swift() {
    let thread = std::thread::Builder::new();
    let thread = if cfg!(debug_assertions) { thread } else { thread.stack_size(64 * 1024) };
    thread.spawn(check_turns).unwrap().join().unwrap();
}

fn check_turns() {
    for (seed, answer) in (1..).zip(RECORDED_TURNS.lines()) {
        let mut random = Random(SPREAD.wrapping_mul(seed));
        let format = [Format::Bgra, Format::VideoRange, Format::FullRange, Format::VideoRangeAlpha][random.next(4)];
        let most = [3, 40, 40, 150, 600][random.next(5)];
        let size = (1 + random.next(most), 1 + random.next(most));
        let (width, height) = LARGE.get(seed as usize - 1).copied().unwrap_or(size);
        let matrix = random.color();
        let primaries = if seed % 2 == 0 { 3 } else { random.color() };
        let color = Color { matrix, primaries, transfer: random.color() };
        let bytes = random.bytes(Frame::byte_count(format, width, height).unwrap());
        let frame = Frame::new(format, width, height, &bytes, color).unwrap();
        let processors = 1 + seed as usize % 8;
        let (mut pixels, mut turned) = (0_u64, vec![0; width * height * 4]);
        for premultiplied in [true, false] {
            for turn in [Turn::Quarter, Turn::Half, Turn::ThreeQuarters] {
                assert!(frame.turned_bgra_into(turn, premultiplied, processors, &mut turned));
                pixels = pixels.wrapping_mul(3) ^ hash(&turned);
            }
        }
        assert_eq!(pixels.to_string(), answer, "{seed} {format:?} {width}x{height} {color:?}");
    }
}

#[test]
fn a_turn_goes_clockwise() {
    let bytes = [1, 2, 3, 4, 5, 6].map(|pixel| [pixel; 4]);
    let frame = Frame::new(Format::Bgra, 3, 2, bytes.as_flattened(), Color::default()).unwrap();
    for (quarters, pixels) in [
        (0, [1, 2, 3, 4, 5, 6]),
        (1, [4, 1, 5, 2, 6, 3]),
        (2, [6, 5, 4, 3, 2, 1]),
        (3, [3, 6, 2, 5, 1, 4]),
        (-1, [3, 6, 2, 5, 1, 4]),
        (i64::MAX, [3, 6, 2, 5, 1, 4]),
        (i64::MIN, [1, 2, 3, 4, 5, 6]),
    ] {
        let turn = Turn::from_quarters(quarters);
        assert_eq!(turn.is_sideways(), quarters % 2 != 0);
        let mut turned = [0; 24];
        assert!(frame.turned_bgra_into(turn, true, 1, &mut turned));
        assert_eq!(turned, pixels.map(|pixel| [pixel; 4]).as_flattened());
        for wrong in [0, 23] {
            assert!(!frame.turned_bgra_into(turn, true, 1, &mut turned[..wrong]));
        }
    }
}

#[test]
fn sizes_that_do_not_fit_are_refused() {
    let bytes = vec![7; 4096 * 4096 * 4 + 1];
    for format in [Format::Bgra, Format::VideoRange, Format::FullRange, Format::VideoRangeAlpha] {
        for (width, height) in [(1, 1), (3, 5), (8192, 2048), (2048, 8192), (4096, 4096)] {
            let count = Frame::byte_count(format, width, height).unwrap();
            assert!(Frame::new(format, width, height, &bytes[..count], Color::default()).is_some());
            for wrong in [0, count - 1, count + 1] {
                assert!(Frame::new(format, width, height, &bytes[..wrong], Color::default()).is_none());
            }
        }
        for (width, height) in [
            (0, 5),
            (3, 0),
            (0, 0),
            (8193, 1),
            (1, 8193),
            (8192, 2049),
            (4097, 4096),
            (usize::MAX, 1),
            (1, usize::MAX),
            (usize::MAX, usize::MAX),
            (1 << 32, 1 << 32),
        ] {
            assert_eq!(Frame::byte_count(format, width, height), None);
            assert!(Frame::new(format, width, height, &[], Color::default()).is_none());
        }
    }
}

#[test]
fn ready_pixels_are_kept_without_a_copy() {
    let pixels: Vec<u8> = (1..=24).collect();
    let ready = Frame::new(Format::Bgra, 3, 2, &pixels, Color::default()).unwrap().bgra(true, 1);
    assert!(matches!(ready, Cow::Borrowed(ready) if ready == pixels));
    let bytes: Vec<u8> = (0..24).collect();
    for primaries in [1, 3] {
        let color = Color { primaries, ..Color::default() };
        let pixels = Frame::new(Format::Bgra, 3, 2, &bytes, color).unwrap().bgra(true, 1);
        assert!(matches!(pixels, Cow::Borrowed(pixels) if pixels == bytes));
    }
}

#[test]
fn formats_have_the_codes_of_the_planes() {
    let codes = [0x4247_5241, 0x3432_3076, 0x3432_3066, 0x7630_6138, 0, u32::MAX].map(Format::from_code);
    let [bgra, video_range, full_range, video_range_alpha] =
        [Format::Bgra, Format::VideoRange, Format::FullRange, Format::VideoRangeAlpha].map(Some);
    assert_eq!(codes, [bgra, video_range, full_range, video_range_alpha, None, None]);
}

#[test]
fn webm_frames_are_converted_before_resizing_as_in_swift() {
    for (format, premultiplied, expected) in [
        (Format::VideoRangeAlpha, true, [103, 0, 105, 117, 67, 87, 78, 164]),
        (Format::VideoRangeAlpha, false, [255, 0, 255, 117, 127, 137, 139, 164]),
        (Format::VideoRange, true, [203, 0, 212, 255, 111, 119, 125, 255]),
        (Format::FullRange, true, [196, 4, 210, 255, 109, 119, 125, 255]),
        (Format::Bgra, true, [75, 106, 137, 168, 69, 100, 131, 162]),
    ] {
        let bytes: Vec<_> = (0..Frame::byte_count(format, 3, 2).unwrap()).map(|i| (17 + i * 31) as u8).collect();
        let frame = Frame::new(format, 3, 2, &bytes, Color::default()).unwrap();
        let (pixels, opaque) = frame.resized_bgra((2, 1), 12, premultiplied, 1).unwrap();
        assert_eq!(pixels[..8], expected);
        assert_eq!(pixels[8..], [0; 4]);
        assert_eq!(opaque, expected[3] == 255);
    }
}

#[test]
fn opacity_follows_the_swift_stride_over_padded_rows() {
    let bytes = [1, 2, 3, 255, 4, 5, 6, 255];
    let frame = Frame::new(Format::Bgra, 1, 2, &bytes, Color::default()).unwrap();
    let (pixels, opaque) = frame.resized_bgra((1, 2), 5, true, 1).unwrap();
    assert!(!opaque);
    assert!(frame.resized_bgra((1, 2), 8, true, 1).unwrap().1);
    assert_eq!(&*pixels, &[1, 2, 3, 255, 0, 4, 5, 6, 255, 0]);
    assert!(matches!(frame.resized_bgra((1, 2), 4, true, 1), Some((Cow::Borrowed(_), true))));
}

#[test]
fn invalid_output_layouts_are_refused() {
    let frame = Frame::new(Format::Bgra, 1, 1, &[0; 4], Color::default()).unwrap();
    for (width, height, pitch) in [
        (0, 1, 4),
        (1, 0, 4),
        (8193, 1, 8193 * 4),
        (1, 8193, 4),
        (4096, 4097, 4096 * 4),
        (1, 1, 3),
        (1, 2, 64 * 1024 * 1024 + 1),
        (1, 1, usize::MAX),
    ] {
        assert!(frame.resized_bgra((width, height), pitch, true, 1).is_none());
    }
}
