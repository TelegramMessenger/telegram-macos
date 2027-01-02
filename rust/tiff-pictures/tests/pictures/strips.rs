use crate::writer::{Writer, packed};
use crate::{draw, pixels, reds, stops};
use std::sync::Mutex;

fn compressed(width: usize, height: usize, compression: i64, cells: Vec<Vec<u8>>) -> Writer {
    Writer::new(width, height, cells).with(259, &[compression])
}

#[test]
fn old_lzw_is_read() {
    let values: Vec<u8> = (0..600).map(|index| (index * index / 3) as u8).collect();
    let width = |next| {
        if next < 512 {
            9
        } else if next < 1024 {
            10
        } else {
            11
        }
    };
    let letters = values.iter().zip(257..).map(|(value, next)| (u32::from(*value), width(next)));
    let codes: Vec<_> = [(256, 9)].into_iter().chain(letters).collect();
    assert_eq!(reds(&compressed(20, 30, 5, vec![packed(&codes, true)]).file()), Some(values));
}

#[test]
fn deflate_rows_stay_until_the_damage() {
    let stored = vec![0x78, 0x01, 0, 4, 0, 0xfb, 0xff, 1, 2, 3, 4];
    let tail = [&stored[..], &[7]].concat();
    assert_eq!(reds(&compressed(2, 2, 8, vec![stored.clone()]).file()).unwrap(), [1, 2, 3, 4]);
    assert_eq!(reds(&compressed(2, 1, 8, vec![stored]).file()).unwrap(), [1, 2]);
    assert_eq!(reds(&compressed(2, 3, 8, vec![tail]).file()).unwrap(), [1, 2, 3, 4, 0, 0]);
}

#[test]
fn a_missing_length_of_a_single_strip_is_the_rest_of_the_file() {
    let cells: [(i64, &[u8]); 3] =
        [(1, &[5, 6, 7, 8]), (32773, &[3, 5, 6, 7, 8]), (8, &[0x78, 0x01, 1, 4, 0, 0xfb, 0xff, 5, 6, 7, 8])];
    for (compression, cell) in cells {
        for length in [&[0][..], &[]] {
            let writer = compressed(2, 2, compression, vec![cell.to_vec()]).with(279, length);
            assert_eq!(reds(&writer.file()).unwrap(), [5, 6, 7, 8], "{compression} {length:?}");
        }
    }
}

#[test]
fn a_stop_is_asked_inside_a_strip() {
    let clear = packed(&vec![(256, 9); 1 << 18], false);
    let cases = [
        (5, 8, 1, clear),
        (32773, 8, 1, vec![0x80; 1 << 18]),
        (3, 1, 1, vec![0; 1 << 15]),
        (4, 1, 128, vec![0xff; 16]),
        (2, 1, 128, vec![0x98; 128]),
        (32771, 1, 128, vec![0x98; 256]),
    ];
    for (compression, bits, height, cell) in cases {
        let file = compressed(8, height, compression, vec![cell]).with(258, &[bits]).file();
        assert!(stops(&file, 1, 1, 4), "{compression}");
    }
}

#[test]
fn missing_and_damaged_strips_stay_blank() {
    let plain = Writer::new(2, 3, vec![vec![10, 20], vec![30, 40], vec![50, 60]]).with(278, &[1]);
    let moved = plain.clone().with(273, &[8, 10, 1 << 31]);
    assert_eq!(reds(&moved.file()).unwrap(), [10, 20, 30, 40, 0, 0]);
    assert_eq!(reds(&plain.with(273, &[8]).file()).unwrap(), [10, 20, 0, 0, 0, 0]);
    let packs = compressed(4, 2, 32773, vec![vec![1, 7, 8, 5, 9], vec![253, 6]]).with(278, &[1]);
    assert_eq!(reds(&packs.file()).unwrap(), [7, 8, 0, 0, 6, 6, 6, 6]);
    let damaged = compressed(4, 2, 5, vec![vec![0x80, 0x01, 0x40, 0x7f], vec![0xff]]).with(278, &[1]);
    assert_eq!(reds(&damaged.file()).unwrap()[..2], [5, 3]);
    for (compression, bits) in [(3, 1), (4, 1), (5, 8), (8, 8), (32946, 8), (32773, 8)] {
        let empty = compressed(4, 1, compression, vec![Vec::new()]).with(258, &[bits]);
        assert_eq!(reds(&empty.file()).unwrap(), [0; 4], "{compression}");
    }
}

#[test]
fn jpeg_strips_get_their_tables_and_colors() {
    let start = [0xff, 0xd8];
    let frame: &[u8] =
        &[0xff, 0xc0, 0, 17, 8, 0, 2, 0, 2, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0, 0xff, 0xda, 0, 2, 0xff, 0xd9];
    let table: &[u8] = &[0xff, 0xfe, 0, 3, 7];
    for (photometric, transform) in [(2, 0), (6, 1)] {
        let tables: Vec<i64> = [&start[..], table, &[0xff, 0xd9]].concat().into_iter().map(i64::from).collect();
        let strip = [&start, frame].concat();
        let writer = compressed(2, 5, 7, vec![strip.clone(), strip, Vec::new()]).samples(8, 3, photometric);
        let writer = writer.with(278, &[2]).with(347, &tables);
        let seen = Mutex::new(Vec::new());
        let found = draw(&writer.file(), 0, None, false, &|strip, width, height| {
            seen.lock().unwrap().push(strip.to_vec());
            Some(vec![40; width * height * 4])
        });
        assert_eq!(found.unwrap(), [[40, 40, 40, 255].repeat(8), [0, 0, 0, 255].repeat(2)].concat());
        let adobe = [0xff, 0xee, 0, 14, 0x41, 0x64, 0x6f, 0x62, 0x65, 0, 100, 0, 0, 0, 0, transform];
        let seen = seen.into_inner().unwrap();
        assert_eq!(seen.len(), 2);
        assert_eq!(seen[0], [&start[..], &adobe, table, frame].concat());
        let wider = writer.with(256, &[3]).file();
        let found = draw(&wider, 0, None, false, &|_, _, _| panic!("a strip of another width"));
        assert_eq!(found.unwrap(), [0, 0, 0, 255].repeat(15));
    }
    assert_eq!(pixels(&compressed(2, 2, 7, vec![frame.to_vec()]).samples(8, 4, 5).file()), None);
}

#[test]
fn lzw_cancellation_stops_on_early_checks() {
    let clear = [0x80u8, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01, 0x00].repeat(1 << 15);
    let file = compressed(8, 1, 5, vec![clear]).file();
    for last in [1, 2, 4] {
        assert!(stops(&file, 1, 1, last), "{last}");
    }
}
