mod cases;
use cases::{Case, Mode};
use telegram_jpeg_writer::{
    encode,
    photo::{self, Layout},
};

const OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
fn digest(start: u64, data: &[u8]) -> u64 {
    data.iter().fold(start, |hash, &b| (hash ^ u64::from(b)).wrapping_mul(0x100_0000_01b3))
}

#[test]
fn swift_files() {
    let cases = cases::corpus();
    let (records, tail) = include_bytes!("swift.bin").as_chunks::<12>();
    assert!(tail.is_empty());
    assert_eq!(records.len(), cases.len());
    for (i, (case, record)) in cases.iter().zip(records).enumerate() {
        let file = case.write(&case.pixels(), &case.profile());
        let size = u32::from_le_bytes(record[..4].try_into().expect("length")) as usize;
        let hash = u64::from_le_bytes(record[4..].try_into().expect("hash"));
        assert_eq!(file.is_some(), size != 0, "case {i}: {case:?}");
        let bytes = file.unwrap_or_default();
        assert_eq!((bytes.len(), digest(OFFSET, &bytes)), (size, hash), "case {i}: {case:?}");
        let sample: &[u8] = match i {
            0 => include_bytes!("pixel.jpg"),
            5 => include_bytes!("checks.jpg"),
            28 => include_bytes!("alpha.jpg"),
            31 => include_bytes!("half.jpg"),
            33 => include_bytes!("profile.jpg"),
            _ => continue,
        };
        assert_eq!(bytes, sample);
    }
}

fn on_threads(case: &Case, pixels: &[u8], layout: Layout, threads: usize) -> Option<Vec<u8>> {
    let row = case.width as usize * 4;
    let rows = |rows: std::ops::Range<usize>| pixels.get(rows.start * row..rows.end * row);
    photo::encode_rows_on(case.width, case.height, case.quality as f32, layout, threads, rows)
}

#[test]
fn threads_write_the_same_file() {
    let mut cases = vec![Case::new(3000, 3100, 0.9, Mode::Bgrx, 1)];
    for (width, height) in [(1, 17), (16, 33), (17, 200), (333, 161), (1200, 90), (64, 1300)] {
        for pattern in 0..17 {
            cases.push(Case::new(width, height, f64::from(pattern % 5) * 0.2 + 0.2, Mode::Bgrx, pattern));
        }
    }
    for case in cases {
        let pixels = case.pixels();
        for layout in [Layout::Bgrx, Layout::PremultipliedRgba] {
            let expected = on_threads(&case, &pixels, layout, 1);
            assert!(expected.is_some());
            for threads in [2, 3, 7] {
                assert!(on_threads(&case, &pixels, layout, threads) == expected, "{threads} threads: {case:?}");
            }
        }
    }
}

#[test]
fn row_order_and_limits() {
    assert!(photo::fits(65500, 8196));
    assert!(!photo::fits(65500, 8197));
    let mut asked = Vec::new();
    let file = photo::encode_rows(5, 37, 0.8, Layout::Bgrx, |rows| {
        let size = rows.len() * 20;
        asked.push(rows);
        Some(vec![77; size])
    });
    assert_eq!(asked, [0..16, 16..32, 32..37]);
    assert!(file.is_some());
    assert_eq!(file, photo::encode(5, 37, &[77; 740], 0.8, Layout::Bgrx));
    assert!(
        photo::encode_rows(8, 20, 0.8, Layout::Bgrx, |rows| Some(vec![1; if rows.start == 0 { 512 } else { 127 }]))
            .is_none()
    );
    assert!(photo::encode(1, 1, &[0; 5], 1., Layout::Bgrx).is_none());
    assert!(encode(65500, 65500, &[], 1., None).is_none());
}

#[test]
fn flatten_on_white() {
    let source = Case::new(21, 19, 0.83, Mode::Bgrx, 2).pixels();
    let opaque: Vec<_> = source.as_chunks::<4>().0.iter().flat_map(|&[b, g, r, _]| [r, g, b, 255]).collect();
    let bgr = photo::encode(21, 19, &source, 0.83, Layout::Bgrx);
    assert!(bgr.is_some());
    assert_eq!(bgr, photo::encode(21, 19, &opaque, 0.83, Layout::PremultipliedRgba));
    let clear = [0, 0, 0, 0, 99, 20, 5, 128, 255, 255, 255, 10];
    let white = [255, 255, 255, 0, 132, 147, 226, 0, 255, 255, 255, 0];
    assert_eq!(
        photo::encode(3, 1, &clear, 1., Layout::PremultipliedRgba),
        photo::encode(3, 1, &white, 1., Layout::Bgrx)
    );
}

#[test]
fn portable_export_digests() {
    let mut seed = 1u64;
    let mut noise = |n| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        ((seed >> 33) % (n as u64)) as u8
    };
    let expected = [
        0xdacc_3c2a_40bf_104d,
        0x4c74_cc12_2b51_0dae,
        0xee49_e846_3df8_f437,
        0x90ba_a785_d20e_a117,
        0xf91a_c35d_1d47_74fe,
        0x3ac3_7eac_443d_df19,
    ];
    for (kind, hash) in expected.into_iter().enumerate() {
        let mut total = OFFSET;
        for (w, h) in [(1, 1), (8, 8), (7, 9), (33, 17), (24, 41), (301, 113)] {
            let mut input = Vec::new();
            for y in 0..h {
                for x in 0..w {
                    let pixel = match kind {
                        0 => std::array::from_fn(|_| noise(256)),
                        1 => [noise(2) * 255, noise(2) * 255, noise(2) * 255, 255],
                        2 => [31, 140, 219, 255],
                        3 => {
                            if (x / 24 + y / 16) % 2 == 0 {
                                [250, 250, 252, 255]
                            } else {
                                [(x % 5 * 50) as u8, 90, 0, 255]
                            }
                        }
                        4 => [x as u8, y as u8, (x + y) as u8, 255],
                        _ => [noise(y % 200 + 1), 0, noise(y % 200 + 1), (y % 200) as u8],
                    };
                    input.extend_from_slice(&pixel);
                }
            }
            for quality in [0f32, 0.3, 0.5, 0.9, 1.] {
                let bytes = encode(w, h, &input, quality.into(), None).expect("valid image");
                total = digest(total, &bytes);
            }
        }
        assert_eq!(total, hash, "pattern {kind}");
    }
}
