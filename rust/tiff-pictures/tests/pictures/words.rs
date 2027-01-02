use crate::profile::{P3, rgb};
use crate::writer::{Writer, lzw, words, zlib};
use crate::{assert_close, pixels, reds};

fn picture(width: usize, samples: usize, photometric: i64, values: &[u32], is_little: bool) -> Writer {
    Writer::new(width, 1, vec![words(values, is_little)]).samples(32, samples, photometric).order(is_little)
}

fn whole(writer: Writer, samples: usize) -> Writer {
    writer.with(339, &vec![1; samples])
}

#[test]
fn words_are_read_with_and_without_a_predictor() {
    let values = [0, 0x0080_0000, 0x0100_0000, 0x4000_0000, 0x8000_0000, 0xc000_0000, 0xffff_ffff_u32];
    let expected = [0, 0, 1, 64, 128, 191, 255];
    let before = [&[0], &values[..6]].concat();
    let differences: Vec<u32> = values.iter().zip(before).map(|(value, before)| value.wrapping_sub(before)).collect();
    for is_little in [true, false] {
        assert_eq!(reds(&picture(7, 1, 1, &values, is_little).file()).unwrap(), expected);
        let raw = words(&differences, is_little);
        for (compression, cell) in [(5, lzw(&raw)), (8, zlib(&raw)), (32946, zlib(&raw))] {
            let writer = Writer::new(7, 1, vec![cell]).samples(32, 1, 1).order(is_little);
            let file = whole(writer, 1).with(259, &[compression]).with(317, &[2]).file();
            assert_eq!(reds(&file).unwrap(), expected, "{compression} {is_little}");
        }
        let white = whole(picture(3, 1, 0, &[0, 0x8000_0000, 0xffff_ffff], is_little), 1);
        assert_eq!(reds(&white.file()).unwrap(), [255, 127, 0]);
    }
}

#[test]
fn words_have_alpha_and_planes() {
    let colors = [0xc800_0000, 0x6400_0000, 0x3200_0000, 0x8000_0000, 0xffff_ffff, 0, 0x8000_0000, 0xffff_ffff];
    let chunky = whole(picture(2, 4, 2, &colors, true), 4).with(338, &[2]);
    assert_eq!(pixels(&chunky.file()).unwrap(), [100, 50, 25, 128, 255, 0, 128, 255]);
    let planes = [[0xffff_ffff, 0x4000_0000], [0x8000_0000, 0xc000_0000], [0, 0x2000_0000]];
    let planar = Writer::new(2, 1, planes.map(|plane| words(&plane, true)).to_vec()).samples(32, 3, 2);
    assert_eq!(pixels(&whole(planar, 3).with(284, &[2]).file()).unwrap(), [255, 128, 0, 255, 64, 191, 32, 255]);
}

#[test]
fn words_follow_their_profile() {
    let p3 = picture(1, 3, 2, &[0xcccc_cccc, 0x6666_6666, 0x3333_3333], true);
    assert_close(pixels(&whole(p3, 3).with(34675, &rgb(P3)).file()), &[219, 94, 31, 255], 1);
}

#[test]
fn words_are_read_from_tiles() {
    let color = |x: usize, y: usize| [(x % 19) as u32 * 220_000_000, (y % 17) as u32 * 250_000_000, 0x8000_0000];
    let tile = |index: usize| {
        let (left, top) = (index % 2 * 16, index / 2 * 16);
        let row = |y: usize| {
            let mut row: Vec<u32> = (left..left + 16).flat_map(|x| color(x, y)).collect();
            (3..row.len()).rev().for_each(|place| row[place] = row[place].wrapping_sub(row[place - 3]));
            words(&row, true)
        };
        zlib(&(top..top + 16).flat_map(row).collect::<Vec<_>>())
    };
    let tiled = whole(Writer::new(19, 17, (0..4).map(tile).collect()).samples(32, 3, 2), 3);
    let tiled = tiled.with(259, &[8]).with(317, &[2]).tiles(16, 16);
    let flat: Vec<u32> = (0..17).flat_map(|y| (0..19).flat_map(move |x| color(x, y))).collect();
    let flat = whole(Writer::new(19, 17, vec![words(&flat, true)]).samples(32, 3, 2), 3);
    let expected = pixels(&flat.file());
    assert!(expected.is_some());
    assert_eq!(pixels(&tiled.file()), expected);
}
