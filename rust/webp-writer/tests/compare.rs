mod cases;

use cases::Case;
use std::sync::atomic::{AtomicUsize, Ordering};
use telegram_webp_writer::{ColorSpace, encode};

const DECIDED_BY_THE_LAST_BIT_OF_LOG2: [(i64, i64, u8); 7] =
    [(3, 10, 8), (3, 10, 9), (4, 10, 8), (4, 10, 9), (5, 10, 9), (11, 8, 8), (12, 10, 8)];

const WHOLE: u8 = 0;
const SHARP: u8 = 1;
const SOFT: u8 = 2;
const NOISY: u8 = 3;
const EMPTY: u8 = 4;
const STEPS: u8 = 5;

fn digest(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325u64, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3))
}

fn check(index: usize, case: Case, record: &[u8; 12]) {
    if DECIDED_BY_THE_LAST_BIT_OF_LOG2.contains(&(case.width, case.height, case.pattern)) {
        return;
    }
    let space = if case.p3 { ColorSpace::DisplayP3 } else { ColorSpace::Srgb };
    let result = encode(case.width, case.height, &case.pixels(), space, case.quality);
    let bytes = result.as_deref().unwrap_or_default();
    let size = u32::from_le_bytes(record[..4].try_into().expect("record size")) as usize;
    let hash = u64::from_le_bytes(record[4..].try_into().expect("record digest"));
    assert_eq!(result.is_some(), size > 0, "case {index}: {case:?}");
    assert_eq!((bytes.len(), digest(bytes)), (size, hash), "case {index}: {case:?}");
    let sample: &[u8] = match index {
        0 => include_bytes!("pixel.webp"),
        2 => include_bytes!("soft.webp"),
        3 => include_bytes!("sharp.webp"),
        4 => include_bytes!("noise.webp"),
        11 => include_bytes!("odd.webp"),
        _ => return,
    };
    assert_eq!(bytes, sample, "case {index}");
}

#[test]
fn swift_files() {
    let cases = cases::corpus();
    let (expected, rest) = include_bytes!("swift.bin").as_chunks::<12>();
    assert!(rest.is_empty());
    assert_eq!(cases.len(), expected.len());
    let next = AtomicUsize::new(0);
    std::thread::scope(|scope| {
        for _ in 0..std::thread::available_parallelism().map_or(1, usize::from) {
            scope.spawn(|| {
                loop {
                    let index = next.fetch_add(1, Ordering::Relaxed);
                    let Some(&case) = cases.get(index) else { return };
                    check(index, case, &expected[index]);
                }
            });
        }
    });
}

#[test]
fn rejects_invalid_input() {
    let pixels = [255; 64];
    let write = |w, h, p: &[u8], q| encode(w, h, p, ColorSpace::Srgb, q);
    for q in [-1., 100.5, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert!(write(4, 4, &pixels, q).is_none())
    }
    for (w, h) in [(0, 4), (4, 0), (-4, -4), (4, 5), (16384, 1), (i64::MAX, i64::MAX), (i64::MAX, 4), (16383, 16383)] {
        assert!(write(w, h, &pixels, 90.).is_none());
    }
    assert!(write(4, 4, &pixels[..63], 90.).is_none());
    assert!(encode(4, 4, &pixels, ColorSpace::DisplayP3, 90.).is_none());
    assert!(write(4, 4, &pixels, 0.).is_some());
}

fn chunks(width: i64, height: i64, cut: u8, quality: f64) -> Vec<(String, Vec<u8>)> {
    let pixels = Case::new(width, height, quality, cut).pixels();
    let file = encode(width, height, &pixels, ColorSpace::Srgb, quality).unwrap();
    let size = |start: usize| u32::from_le_bytes(file[start..start + 4].try_into().unwrap()) as usize;
    assert_eq!((&file[..4], &file[8..12], size(4)), (&b"RIFF"[..], &b"WEBP"[..], file.len() - 8));
    let (mut chunks, mut start) = (Vec::new(), 12);
    while start < file.len() {
        let end = start + 8 + size(start + 4);
        let name = String::from_utf8(file[start..start + 4].to_vec()).unwrap();
        chunks.push((name, file[start + 8..end].to_vec()));
        start = end.next_multiple_of(2);
    }
    assert_eq!(start, file.len());
    chunks
}

#[test]
fn a_picture_is_the_one_of_libwebp() {
    for (width, height, cut, quality, picture, alpha) in [
        (1, 1, WHOLE, 90.0, 0xaefa_7a50_46ad_5020, None),
        (1, 1, EMPTY, 90.0, 0x0544_c786_adb9_98c0, Some(0x0832_8807_b4eb_6fed)),
        (16, 16, SOFT, 90.0, 0x8f37_d39d_9eb2_1c79, Some(0xb43b_f8df_48c5_f5bc)),
        (17, 33, SHARP, 90.0, 0x12ca_3aec_3c73_a7e2, Some(0xde99_f892_2b30_e7e2)),
        (33, 17, NOISY, 90.0, 0xccfa_32ac_eb1f_5cf5, Some(0x186e_d06a_c94a_fdd7)),
        (48, 40, STEPS, 90.0, 0xdfe2_7454_61da_ac15, Some(0x8e2d_932d_000f_7f61)),
        (96, 80, WHOLE, 90.0, 0xc9a1_8e44_a112_4366, None),
        (96, 80, SOFT, 90.0, 0xd6dc_dbd7_fa8f_7ba9, Some(0x4759_8b9d_e485_a051)),
        (70, 50, EMPTY, 90.0, 0x487f_ef75_6b1b_455c, Some(0x50eb_641f_65ec_97b5)),
        (64, 64, NOISY, 100.0, 0xcd8d_74b1_5f57_ddea, Some(0x2f70_9f3c_67f3_1c4b)),
        (64, 64, WHOLE, 100.0, 0xa8b5_de98_1d2a_1840, None),
        (90, 60, SHARP, 50.0, 0xe970_7367_f255_0599, Some(0x6d62_189c_bc37_4e2d)),
        (90, 60, WHOLE, 0.0, 0x6435_7a19_214e_6860, None),
    ] {
        let chunks = chunks(width, height, cut, quality);
        let label = format!("{width} x {height}, cut {cut} at {quality}");
        let names: Vec<_> = chunks.iter().map(|(name, _)| &name[..]).collect();
        let expected: &[&str] = if alpha.is_some() { &["VP8X", "ALPH", "VP8 "] } else { &["VP8 "] };
        assert_eq!(names, expected, "{label}");
        assert_eq!(digest(&chunks.last().unwrap().1), picture, "{label}");
        assert_eq!(alpha.map(|_| digest(&chunks[1].1)), alpha, "{label}");
    }
}

#[test]
fn canvas_size_and_alpha_are_declared() {
    assert_eq!(chunks(300, 2, SHARP, 90.0)[0].1, [0x10, 0, 0, 0, 43, 1, 0, 1, 0, 0]);
}

#[test]
fn alpha_is_smaller_than_its_pixels() {
    for (cut, most) in [(SHARP, 160), (SOFT, 700), (NOISY, 12_289), (EMPTY, 16), (STEPS, 120)] {
        let chunks = chunks(128, 96, cut, 90.0);
        assert_eq!(chunks[1].0, "ALPH");
        assert!(chunks[1].1.len() <= most, "cut {cut}: {}", chunks[1].1.len());
    }
}
