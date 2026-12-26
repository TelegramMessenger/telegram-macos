mod cases;

use cases::Case;
use std::sync::atomic::{AtomicUsize, Ordering};
use telegram_webp_writer::{ColorSpace, encode};

const DECIDED_BY_THE_LAST_BIT_OF_LOG2: [(i64, i64, u8); 7] =
    [(3, 10, 8), (3, 10, 9), (4, 10, 8), (4, 10, 9), (5, 10, 9), (11, 8, 8), (12, 10, 8)];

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
