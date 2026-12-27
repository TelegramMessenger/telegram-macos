#![forbid(unsafe_code)]

use std::borrow::Cow;
use telegram_pixel_buffer::{Format, Layout};

const RECORDED: &str = include_str!("resized.txt");

struct Random(u64);

impl Random {
    fn next(&mut self, bound: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        ((self.0 >> 24) % bound as u64) as usize
    }
}

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |state, byte| (state ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3))
}

fn answer(seed: u64) -> u64 {
    let mut random = Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15));
    let format = [Format::Rgba8, Format::Bgra8, Format::Bgra8, Format::Rgba16, Format::Rgba16Float][random.next(5)];
    let most = [(3, 3), (40, 40), (150, 90), (4, 1200), (1200, 4)][random.next(5)];
    let times = 1 + random.next(5);
    let is_whole = random.next(3) == 0;
    let (mut width, mut height) = (1 + random.next(most.0), 1 + random.next(most.1));
    let mut target = (1 + random.next(most.0 * 3 / 2), 1 + random.next(most.1 * 3 / 2));
    if is_whole {
        target = ((width / times).max(1), (height / times).max(1));
        (width, height) = (target.0 * times, target.1 * times);
    }
    let step = if matches!(format, Format::Rgba8 | Format::Bgra8) { 4 } else { 8 };
    let bytes_per_row = width * step + random.next(3) * random.next(9);
    let offset = random.next(2) * random.next(9);
    let opaque = random.next(2) == 0;
    let look = random.next(4);
    let count = offset + bytes_per_row * height + random.next(6);
    let data: Vec<u8> = (0..count)
        .map(|_| match look {
            0 => 255,
            1 => [0, 1, 127, 128, 254, 255][random.next(6)],
            _ => random.next(256) as u8,
        })
        .collect();
    let layout = Layout { width, height, bytes_per_row, offset, format, opaque };
    layout.resized(&data, target.0, target.1).map_or(0, |pixels| hash(&pixels))
}

fn picture(format: Format, width: usize, height: usize) -> Layout {
    Layout { width, height, bytes_per_row: width * 4, offset: 0, format, opaque: false }
}

#[test]
fn pictures_of_every_kind_have_the_pixels_of_swift() {
    assert_eq!(RECORDED.lines().count(), 600);
    for (seed, line) in (1..).zip(RECORDED.lines()) {
        assert_eq!(answer(seed), line.parse().unwrap(), "{seed}");
    }
}

#[test]
fn a_large_picture_is_the_same_on_several_threads() {
    let (width, height) = (2100, 1500);
    let data: Vec<u8> = (0..width * height * 4).map(|at| ((at * 2917) >> 6) as u8).collect();
    let layout = picture(Format::Bgra8, width, height);
    let swapped = layout.pixels(&data).unwrap();
    for target in [(700, 500), (1050, 750), (525, 375), (640, 457), (1, 1)] {
        let expected = picture(Format::Rgba8, width, height).resized(&swapped, target.0, target.1);
        assert!(layout.resized(&data, target.0, target.1) == expected, "{target:?}");
    }
}

#[test]
fn an_opaque_picture_ignores_its_fourth_byte() {
    let layout = Layout { opaque: true, ..picture(Format::Bgra8, 2, 2) };
    let data = [10, 20, 30, 0, 20, 30, 40, 9, 10, 20, 30, 0, 20, 30, 40, 7];
    assert_eq!(layout.resized(&data, 1, 1).as_deref(), Some(&[35, 25, 15, 255][..]));
    assert_eq!(layout.resized(&data, 1, 2).as_deref(), Some(&[35, 25, 15, 255, 35, 25, 15, 255][..]));
}

#[test]
fn the_same_size_of_packed_rgba_is_borrowed() {
    let data = [9, 1, 2, 3, 4, 5, 6, 7, 8];
    let layout = Layout { offset: 1, ..picture(Format::Rgba8, 2, 1) };
    assert!(matches!(layout.resized(&data, 2, 1), Some(Cow::Borrowed(pixels)) if std::ptr::eq(pixels, &data[1..])));
}

#[test]
fn sizes_that_do_not_fit_are_refused() {
    let data = [7; 64];
    let layout = picture(Format::Bgra8, 4, 4);
    assert!(layout.resized(&data, 4096, 4096).is_some());
    for (width, height) in
        [(0, 1), (1, 0), (4097, 4096), (4096, 4097), (1 << 24, 2), (usize::MAX, 1), (1, usize::MAX), (usize::MAX, 9)]
    {
        assert_eq!(layout.resized(&data, width, height), None, "{width}x{height}");
    }
}

#[test]
fn damaged_layouts_are_refused() {
    let data = [7; 64];
    for format in [Format::Rgba8, Format::Bgra8, Format::Rgba16] {
        let layout = Layout { bytes_per_row: 16, ..picture(format, 2, 2) };
        assert!(layout.resized(&data, 1, 1).is_some());
        for damaged in [
            Layout { width: 0, ..layout },
            Layout { height: 0, ..layout },
            Layout { width: 5, ..layout },
            Layout { height: 5, ..layout },
            Layout { offset: 33, ..layout },
            Layout { offset: usize::MAX, ..layout },
            Layout { width: usize::MAX, ..layout },
            Layout { height: usize::MAX, ..layout },
            Layout { width: usize::MAX, height: usize::MAX, bytes_per_row: usize::MAX, ..layout },
            Layout { bytes_per_row: 0, ..layout },
            Layout { format: Format::Rgba16Float, ..layout },
        ] {
            assert_eq!(damaged.resized(&data, 1, 1), None, "{damaged:?}");
        }
    }
}
