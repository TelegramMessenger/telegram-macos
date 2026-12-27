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
