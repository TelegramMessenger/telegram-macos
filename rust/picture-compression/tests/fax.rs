#![forbid(unsafe_code)]

use telegram_picture_compression::{FaxReader, Layout, Scheme};

#[test]
fn unchanged_rows_cross_bytes_before_a_white_row() {
    let source = [35, 162, 58, 35, 162, 58, 35, 175, 255, 255, 17, 17, 16, 1, 0, 16];
    let layout = Layout { scheme: Scheme::Compared, alignment: 1 };
    let mut reader = FaxReader::new(&source, 10, layout, || false);
    assert_eq!(reader.rows(4), [0x55, 0x40, 0x55, 0x40, 0x55, 0x40, 0, 0]);
    assert_eq!(reader.used_bytes(), 13);
    reader.skip_end();
    assert_eq!(reader.used_bytes(), source.len());

    let mut reader = FaxReader::new(&source, 10, layout, || false);
    for expected in [[0x55, 0x40], [0x55, 0x40], [0x55, 0x40], [0, 0]] {
        let mut row = [255; 2];
        assert_eq!(reader.read(&mut row), 2);
        assert_eq!(row, expected);
    }
    assert_eq!(reader.used_bytes(), 13);
}

#[test]
fn a_vertical_run_can_end_with_a_pass() {
    let source = [35, 162, 58, 35, 162, 58, 35, 175, 241, 255, 136, 136, 192, 4, 0, 64];
    let layout = Layout { scheme: Scheme::Compared, alignment: 1 };
    let mut reader = FaxReader::new(&source, 10, layout, || false);
    assert_eq!(reader.rows(4), [0x55, 0x40, 0x55, 0, 0x55, 0, 0, 0]);
    assert_eq!(reader.used_bytes(), 13);
    reader.skip_end();
    assert_eq!(reader.used_bytes(), source.len());
}

fn rows(source: &[u8], width: usize, count: usize, scheme: Scheme, alignment: usize) -> Vec<u8> {
    FaxReader::new(source, width, Layout { scheme, alignment }, || false).rows(count)
}

#[test]
fn rows_of_every_layout_are_read() {
    assert_eq!(rows(&[0x83, 0x83], 8, 2, Scheme::Plain, 1), [0x1f, 0x1f]);
    let lines = Scheme::Lines { is_compared: false };
    assert_eq!(rows(&[0x00, 0x18, 0x30, 0x01, 0x83], 8, 2, lines, 1), [0x1f, 0x1f]);
    let compared = [0x26, 0xa2, 0xff, 0xe0, 0x02, 0x00, 0x20];
    assert_eq!(rows(&compared, 16, 4, Scheme::Compared, 1), [0xff, 0, 0xff, 0, 0xff, 0, 0xff, 0]);
    assert_eq!(rows(&[0x35, 0x80, 0x35, 0x80], 3, 2, Scheme::Plain, 8), [0xe0, 0xe0]);
}

#[test]
fn damaged_rows_stop() {
    assert_eq!(rows(&[], 8, 3, Scheme::Compared, 1), [0]);
    assert_eq!(rows(&[0x83, 0, 0], 8, 3, Scheme::Plain, 1).first(), Some(&0x1f));
    let lines = [false, true].map(|is_compared| Scheme::Lines { is_compared });
    for scheme in [Scheme::Plain, lines[0], lines[1], Scheme::Compared] {
        for value in 0..=255 {
            assert!(rows(&[value; 40], 100, 9, scheme, 1).len() <= 13 * 9);
        }
    }
}

#[test]
fn a_stop_ends_the_rows_before_the_first_one() {
    let layout = Layout { scheme: Scheme::Plain, alignment: 1 };
    let mut reader = FaxReader::new([0x83], 8, layout, || true);
    let read = reader.rows(1);
    assert!(read.is_empty(), "{read:?}");
}

#[test]
fn rows_over_the_largest_output_are_refused() {
    let most = 256 << 20;
    assert_eq!(rows(&[0x83], 8, most, Scheme::Plain, 1).first(), Some(&0x1f));
    assert_eq!(rows(&[0x83], 8, most + 1, Scheme::Plain, 1), []);
    assert_eq!(rows(&[0x83], 16, most / 2 + 1, Scheme::Plain, 1), []);
    assert_eq!(rows(&[0x83], 8 * most, usize::MAX, Scheme::Plain, 1), []);
}

#[test]
fn plain_rows_spanning_word_boundaries_match_expected_bits() {
    let pack = |bits: &str| {
        let mut bytes = vec![0u8; bits.len().div_ceil(8)];
        for (i, b) in bits.bytes().enumerate() {
            if b == b'1' {
                bytes[i / 8] |= 1 << (7 - i % 8);
            }
        }
        bytes
    };
    let white_codes = [
        (0usize, "00110101"),
        (1, "000111"),
        (2, "0111"),
        (3, "1000"),
        (4, "1011"),
        (5, "1100"),
        (6, "1110"),
        (7, "1111"),
        (63, "00110100"),
    ];
    let white_code = |run: usize| white_codes.iter().find(|&&(r, _)| r == run).unwrap().1;
    let black_codes = [
        (1usize, "010"),
        (2, "11"),
        (3, "10"),
        (4, "011"),
        (5, "0011"),
        (6, "0010"),
        (7, "00011"),
        (63, "000001100111"),
    ];
    let black_code = |run: usize| black_codes.iter().find(|&&(r, _)| r == run).unwrap().1;
    for width in [199usize, 200, 201, 255, 256, 257] {
        let mut encoded = String::new();
        let mut expected = vec![0u8; width.div_ceil(8)];
        let mut x = 0usize;
        let mut idx = 0usize;
        while x < width {
            let rem = width - x;
            let wrun = if rem <= 7 {
                rem
            } else if idx % 3 == 0 && rem >= 63 {
                63
            } else {
                2
            };
            encoded.push_str(white_code(wrun));
            x += wrun;
            if x >= width {
                break;
            }
            let rem = width - x;
            let brun = if rem <= 7 {
                rem
            } else if idx % 5 == 0 && rem >= 63 {
                63
            } else {
                3
            };
            encoded.push_str(black_code(brun));
            for p in x..x + brun {
                expected[p / 8] |= 1 << (7 - p % 8);
            }
            x += brun;
            idx += 1;
        }
        assert_eq!(x, width);
        let source = pack(&encoded);
        assert_eq!(rows(&source, width, 1, Scheme::Plain, 1), expected, "width {width}");
    }
}

#[test]
fn read_leaves_buffer_untouched_when_alignment_fails() {
    for (width, alignment, source) in [(1usize, 8usize, [0x01u8]), (2, 16, [0x01])] {
        for scheme in [Scheme::Plain, Scheme::Lines { is_compared: false }] {
            let layout = Layout { scheme, alignment };
            let mut reader = FaxReader::new(source, width, layout, || false);
            let mut buf = vec![0xAAu8; width.div_ceil(8)];
            assert_eq!(reader.read(&mut buf), 0, "w={width} a={alignment}");
            assert!(buf.iter().all(|&b| b == 0xAA), "mutated w={width} a={alignment}");
        }
    }
}
