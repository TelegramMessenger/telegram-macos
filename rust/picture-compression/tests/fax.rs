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
