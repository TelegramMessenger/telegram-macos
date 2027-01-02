use crate::reds;
use crate::writer::{Writer, packed};

const WHITE: [u8; 16] = [255; 16];
const BLACK: [u8; 16] = [0; 16];

fn fax(width: usize, height: usize, compression: i64, cells: Vec<Vec<u8>>) -> Writer {
    Writer::new(width, height, cells).samples(1, 1, 0).with(259, &[compression])
}

#[test]
fn fax_rows_start_on_bytes_or_words() {
    let cells: [(i64, &[u8]); 2] =
        [(2, &[0xa8, 0x35, 0x05, 0xc0, 0xa8]), (32771, &[0xa8, 0, 0x35, 0x05, 0xc0, 0, 0xa8, 0])];
    for (compression, cell) in cells {
        let rows = fax(16, 3, compression, vec![cell.to_vec()]);
        assert_eq!(reds(&rows.file()).unwrap(), [WHITE, BLACK, WHITE].concat(), "{compression}");
        let reversed = fax(16, 1, compression, vec![vec![0xac, 0xa0, 0x03, 0]]).with(266, &[2]);
        assert_eq!(reds(&reversed.file()).unwrap(), BLACK, "{compression}");
        let narrow = fax(11, 1, compression, vec![vec![0xbe, 0x30]]);
        let expected = [255, 255, 255, 255, 0, 0, 255, 255, 255, 0, 0];
        assert_eq!(reds(&narrow.file()).unwrap(), expected, "{compression}");
    }
}

#[test]
fn fax_rows_are_aligned_from_the_start_of_each_strip() {
    let strips: [(i64, &[u8]); 2] = [(2, &[0xa8, 0x35, 0x05, 0xc0]), (32771, &[0xa8, 0, 0x35, 0x05, 0xc0, 0])];
    for (compression, strip) in strips {
        let cells = vec![[strip, &[0]].concat(), strip.to_vec()];
        let rows = fax(16, 4, compression, cells).with(278, &[2]);
        assert_eq!(reds(&rows.file()).unwrap(), [WHITE, BLACK, WHITE, BLACK].concat(), "{compression}");
        let truncated = fax(18, 1, compression, vec![vec![0x35, 0x02]]);
        assert_eq!(reds(&truncated.file()).unwrap(), [255; 18], "{compression}");
        let bytes = Writer::new(16, 1, vec![strip.to_vec()]).with(259, &[compression]);
        assert!(!crate::opens(&bytes.file()));
    }
}

#[test]
fn fax_pages_go_on_after_a_damaged_line() {
    let end: &[(u32, usize)] = &[(1, 12)];
    let line: &[(u32, usize)] = &[(0b1011, 4), (0b11, 2), (0b1000, 4), (0b11, 2)];
    let other: &[(u32, usize)] = &[(0b0111, 4), (0b10, 2), (0b1110, 4)];
    let damaged: &[(u32, usize)] = &[(0b1011, 4), (0b11, 2), (1, 9)];
    let long: &[(u32, usize)] = &[(0b1011, 4), (0b000_0111, 7)];
    let codes = [end, line, end, damaged, end, other, end, line, other, end, long, end, line].concat();
    let found = reds(&fax(11, 6, 3, vec![packed(&codes, false)]).file()).unwrap();
    let rows: Vec<String> =
        found.chunks(11).map(|row| row.iter().map(|red| if *red == 0 { '#' } else { '.' }).collect()).collect();
    let expected = ["....##...##", "....##.....", "..###......", "....##...##", "...........", "....##...##"];
    assert_eq!(rows, expected);
}

#[test]
fn runs_that_do_not_move_are_bounded() {
    let drawn = [255, 255, 255, 255, 0, 0, 0, 0];
    let still = [(1, 3), (0b0011_0101, 8), (0b00_0011_0111, 10)];
    let moves = [(1, 3), (0b1011, 4), (0b011, 3)];
    for (compression, skipped, after_many) in [(4, 0, [255; 8]), (3, 1, drawn)] {
        let row = |count: usize| {
            let codes = [still[skipped..].repeat(count), moves[skipped..].to_vec()].concat();
            reds(&fax(8, 1, compression, vec![packed(&codes, false)]).file()).unwrap()
        };
        assert_eq!(row(20), drawn, "{compression}");
        assert_eq!(row(100), after_many, "{compression}");
    }
}
