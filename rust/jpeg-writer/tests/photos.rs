use telegram_jpeg_writer::{
    encode,
    photo::{self, Layout},
};

#[derive(Clone, Copy, Debug)]
enum Picture {
    Noise,
    Flat,
    Waves,
    Checks,
    Dots,
    Grain,
    Mesh,
    Tiles,
    Ties,
}

use Picture::*;

fn noise(index: usize) -> u8 {
    let mixed = (index as u32 + 1).wrapping_mul(2_654_435_761);
    (mixed ^ mixed >> 15).wrapping_mul(2_246_822_519 >> 21) as u8
}

fn pixels(picture: Picture, width: usize, height: usize) -> Vec<u8> {
    let part = |x: usize, y: usize, channel: usize| match picture {
        Noise => noise(y * width + x + channel * 7919),
        Flat => [200, 30, 90][channel],
        Waves => {
            let ramp = (x * (channel + 2) + y * 3) % 256;
            (if ramp < 128 { ramp * 2 } else { 511 - ramp * 2 }) as u8
        }
        Checks => ((x / 3 + y / 5 + channel) % 2 * 255) as u8,
        Dots => {
            if (x * 7 + y * 31) % 211 == channel {
                255
            } else {
                40
            }
        }
        Grain => ((x + y) / 4 % 128) as u8 + noise(y * width + x + channel * 7919) % 32,
        Mesh => {
            if (x + y) % 2 == (x / 8 + y / 8 * channel) % 2 {
                0
            } else {
                255
            }
        }
        Tiles => (x % 8 * 3 + y % 8 * 3) as u8,
        Ties => [[0, 52, 184], [0, 62, 229], [20, 193, 2], [0, 183, 27]][x / 16 % 4][2 - channel],
    };
    (0..width * height)
        .flat_map(|index| {
            let (x, y) = (index % width, index / width);
            [part(x, y, 0), part(x, y, 1), part(x, y, 2), x as u8]
        })
        .collect()
}

fn digest(file: &[u8]) -> u64 {
    file.iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3))
}

fn check(layout: Layout, cases: &[(Picture, usize, usize, f32, usize, u64)]) {
    for &(picture, width, height, quality, count, expected) in cases {
        let file =
            photo::encode(width as i64, height as i64, &pixels(picture, width, height), quality, layout).unwrap();
        assert_eq!((file.len(), digest(&file)), (count, expected), "{picture:?} {width}x{height} at {quality}");
    }
}

#[test]
fn files_have_the_bytes_of_mozjpeg() {
    check(
        Layout::Bgrx,
        &[
            (Noise, 1, 1, 0.83, 521, 15_199_810_372_680_262_017),
            (Flat, 1, 1, 1.0, 522, 13_482_250_123_653_047_042),
            (Noise, 8, 8, 1.0, 717, 9_073_442_571_189_590_093),
            (Noise, 9, 17, 0.5, 649, 7_816_940_995_406_073_611),
            (Waves, 16, 16, 0.83, 538, 18_100_937_663_563_434_748),
            (Checks, 17, 33, 0.29, 753, 9_461_942_950_580_028_771),
            (Waves, 40, 1, 0.92, 575, 11_121_806_519_922_237_383),
            (Checks, 1, 40, 0.6, 621, 14_132_137_478_321_758_746),
            (Noise, 67, 45, 0.83, 2959, 6_713_158_655_084_546_285),
            (Noise, 48, 32, 1.0, 2751, 5_530_949_506_823_775_009),
            (Waves, 101, 77, 0.83, 1784, 3_086_097_908_605_113_788),
            (Waves, 99, 50, 0.0, 602, 5_289_715_343_224_536_559),
            (Checks, 64, 64, 1.0, 5028, 6_598_843_415_459_142_304),
            (Flat, 200, 120, 0.2, 684, 4_346_470_399_218_104_350),
            (Waves, 130, 95, 0.99, 6230, 3_998_060_287_197_647_659),
            (Grain, 240, 135, 0.83, 5591, 10_249_605_599_512_921_664),
            (Grain, 175, 90, 1.0, 14735, 12_753_338_659_929_222_622),
            (Dots, 300, 200, 0.83, 12146, 3_859_069_083_436_621_058),
            (Dots, 129, 131, 1.0, 15653, 11_722_803_777_819_449_735),
            (Mesh, 160, 96, 0.83, 3502, 5_886_291_166_072_045_938),
            (Mesh, 90, 58, 1.0, 2960, 7_398_457_785_932_986_716),
            (Noise, 160, 90, 0.95, 16045, 507_876_851_801_100_702),
            (Noise, 131, 119, 0.7, 9028, 18_340_007_320_542_915_357),
            (Tiles, 176, 176, 0.83, 2033, 1_131_083_357_481_787_792),
            (Ties, 64, 16, 1.0, 543, 4_963_539_084_395_800_479),
        ],
    );
}

#[test]
fn transparent_pictures_keep_their_bytes() {
    check(
        Layout::PremultipliedRgba,
        &[
            (Grain, 240, 135, 0.83, 5036, 16_432_240_800_329_470_957),
            (Dots, 129, 131, 1.0, 6385, 5_569_291_722_056_717_552),
            (Noise, 160, 90, 0.95, 9946, 16_222_484_442_163_273_464),
            (Flat, 640, 40, 1.0, 3236, 1_325_161_562_259_407_857),
        ],
    );
}

#[test]
fn quality_is_cut_to_a_whole_percent_and_limited() {
    let source = pixels(Waves, 24, 24);
    let file = |quality| photo::encode(24, 24, &source, quality, Layout::Bgrx);
    assert!(file(0.83).is_some());
    assert_eq!(file(0.839), file(0.83));
    assert_ne!(file(0.84), file(0.83));
    assert_eq!(file(-5.0), file(0.01));
    assert_eq!(file(40.0), file(1.0));
    for quality in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
        assert!(file(quality).is_none());
    }
}

#[test]
fn constant_blocks_have_expected_dc_and_escaped_scan_bytes() {
    let cases: [(u8, &[u8]); 3] =
        [(0, &[0xff, 0, 0x3f, 0xfa, 0]), (128, &[0x28, 0x03]), (255, &[0xfe, 0xfe, 0x28, 0x03])];
    for (gray, scan) in cases {
        let profile = include_bytes!("srgb.icc");
        let file = encode(1, 1, &[gray, gray, gray, 255], 1.0, Some(profile)).unwrap();
        assert!(file.windows(profile.len()).any(|bytes| bytes == profile));
        let start = file.windows(4).position(|bytes| bytes == [0xff, 0xda, 0, 12]).unwrap();
        assert_eq!(&file[start + 14..file.len() - 2], scan);
    }
}

#[test]
fn exports_keep_their_exact_bytes() {
    type Part = fn(usize, usize) -> u8;
    let cases: [(&str, usize, usize, f64, u64, Part); 4] = [
        ("colors", 17, 9, 0.1, 16_740_253_786_523_851_447, |place, channel| noise(place * 4 + channel)),
        ("gray", 9, 10, 0.83, 10_653_656_300_542_098_324, |place, _| noise(place)),
        ("half", 8, 8, 1.0, 16_059_551_930_203_562_604, |place, _| if place == 0 { 132 } else { 128 }),
        ("minus half", 8, 8, 1.0, 3_612_486_439_028_709_414, |place, _| if place == 0 { 124 } else { 128 }),
    ];
    for (name, width, height, quality, expected, part) in cases {
        let bytes: Vec<u8> =
            (0..width * height).flat_map(|place| [part(place, 0), part(place, 1), part(place, 2), 255]).collect();
        let file = encode(width as i64, height as i64, &bytes, quality, None).unwrap();
        assert_eq!(digest(&file), expected, "{name}");
    }
}
