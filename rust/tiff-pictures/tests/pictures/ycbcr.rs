use crate::pixels;
use crate::writer::{Writer, lzw, pack_bits, zlib};

const COLORS: [u8; 12] = [76, 85, 255, 150, 44, 21, 29, 255, 107, 128, 128, 128];
const SQUARES: [u8; 32] = [
    254, 0, 0, 255, 255, 44, 44, 255, 0, 255, 1, 255, 0, 205, 0, 255, 255, 104, 104, 255, 255, 144, 144, 255, 0, 155,
    0, 255, 50, 255, 51, 255,
];

fn picture(width: usize, height: usize, parts: [i64; 2], cells: Vec<Vec<u8>>) -> Writer {
    Writer::new(width, height, cells).samples(8, 3, 6).with(530, &parts)
}

fn colors() -> Writer {
    picture(4, 1, [1, 1], vec![COLORS.to_vec()])
}

fn found(writer: &Writer) -> Vec<u8> {
    pixels(&writer.file()).expect("pixels")
}

#[test]
fn ycbcr_is_read_from_every_compression() {
    let mut differences = COLORS;
    (3..12).rev().for_each(|index| differences[index] = COLORS[index].wrapping_sub(COLORS[index - 3]));
    let cells = [
        (1, 1, COLORS.to_vec()),
        (5, 1, lzw(&COLORS)),
        (8, 1, zlib(&COLORS)),
        (32946, 1, zlib(&COLORS)),
        (32773, 1, pack_bits(&COLORS)),
        (8, 2, zlib(&differences)),
    ];
    for (compression, predictor, cell) in cells {
        let writer = picture(4, 1, [1, 1], vec![cell]).with(259, &[compression]).with(317, &[predictor]);
        let expected = [254, 0, 0, 255, 0, 255, 1, 255, 0, 0, 254, 255, 128, 128, 128, 255];
        assert_eq!(found(&writer), expected, "{compression} {predictor}");
    }
}

#[test]
fn ycbcr_follows_its_coefficients_and_levels() {
    let rec709 = colors().with(529, &[2126, 10000, 7152, 10000, 722, 10000]);
    assert_eq!(found(&rec709), [255, 25, 0, 255, 0, 216, 0, 255, 0, 15, 255, 255, 128, 128, 128, 255]);
    let studio = colors().with(532, &[16, 1, 235, 1, 128, 1, 240, 1, 128, 1, 240, 1]);
    assert_eq!(found(&studio), [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 130, 130, 130, 255]);
    let extreme = picture(2, 1, [1, 1], vec![vec![255, 255, 255, 0, 0, 0]]);
    let extreme = extreme.with(529, &[1, 2, 2, 1_000_000, 1, 4]);
    let extreme = extreme.with(532, &[0, 1, 1, 1_000_000_000, 128, 1, 129, 1, 128, 1, 129, 1]);
    assert_eq!(found(&extreme).len(), 8);
}

#[test]
fn ycbcr_of_two_by_two_is_the_standard() {
    let cell = vec![76, 120, 180, 220, 85, 255, 150, 100, 50, 200, 44, 21];
    assert_eq!(found(&picture(4, 2, [2, 2], vec![cell]).without(530)), SQUARES);
    let planes = [&[76, 44, 30, 206, 180, 40, 86, 150][..], &[85, 215], &[255, 22]];
    let planar = picture(4, 2, [2, 2], planes.map(zlib).to_vec());
    assert_eq!(found(&planar.with_all(&[(259, &[8]), (284, &[2]), (317, &[2])])), SQUARES);
}

#[test]
fn ycbcr_of_every_part_size_is_read() {
    let wide = picture(4, 1, [2, 1], vec![vec![76, 200, 85, 255, 150, 50, 44, 21]]);
    assert_eq!(found(&wide), [254, 0, 0, 255, 255, 124, 124, 255, 0, 255, 1, 255, 0, 155, 0, 255]);
    let first = [228, 0, 0, 255, 255, 24, 24, 255, 255, 74, 74, 255, 255, 124, 124, 255];
    assert_eq!(found(&picture(4, 1, [4, 1], vec![vec![50, 100, 150, 200, 85, 255]])), first);
    let second = [238, 0, 0, 255, 255, 34, 34, 255, 255, 84, 84, 255, 255, 134, 134, 255];
    let high = picture(4, 2, [4, 2], vec![vec![50, 100, 150, 200, 60, 110, 160, 210, 85, 255]]);
    assert_eq!(found(&high), [first, second].concat());
    let squares = [&[76; 16][..], &[85, 255], &[150; 16], &[44, 21]].concat();
    let squares = found(&picture(8, 4, [4, 4], vec![squares]));
    assert_eq!(squares[..16], [254, 0, 0, 255].repeat(4));
    assert_eq!(squares[16..32], [0, 255, 1, 255].repeat(4));
}

#[test]
fn ycbcr_of_odd_sizes_drops_the_rest_of_its_parts() {
    let cell = vec![76, 120, 180, 220, 85, 255, 150, 0, 50, 0, 44, 21, 100, 140, 0, 0, 200, 60, 200, 0, 0, 0, 128, 128];
    let expected = [
        [254, 0, 0, 255, 255, 44, 44, 255, 0, 255, 1, 255],
        [255, 104, 104, 255, 255, 144, 144, 255, 0, 155, 0, 255],
        [5, 124, 228, 255, 45, 164, 255, 255, 200, 200, 200, 255],
    ];
    assert_eq!(found(&picture(3, 3, [2, 2], vec![cell]).with(278, &[4])), expected.concat());
    let strips = vec![
        vec![76, 120, 180, 220, 85, 255, 150, 100, 50, 200, 44, 21, 29, 0, 90, 0, 255, 107],
        vec![100, 140, 160, 200, 200, 60, 80, 90, 100, 110, 128, 128, 200, 0, 100, 0, 44, 21],
        vec![50, 100, 0, 0, 85, 255, 150, 200, 0, 0, 44, 21, 250, 0, 0, 0, 128, 128],
    ];
    let strips = found(&picture(5, 5, [2, 2], strips).with(278, &[2]));
    assert_eq!(strips[..4], [254, 0, 0, 255]);
    assert_eq!(strips[24 * 4..], [250, 250, 250, 255]);
}

#[test]
fn ycbcr_is_read_from_tiles() {
    let part = |index: usize| {
        let light = if index / 8 < 4 { 76 } else { 150 };
        let [blue, red] = if index % 8 < 4 { [85, 255] } else { [44, 21] };
        [light, light, light, light, blue, red]
    };
    let cell = zlib(&(0..64).flat_map(part).collect::<Vec<_>>());
    let tiled = found(&picture(16, 16, [2, 2], vec![cell]).with(259, &[8]).tiles(16, 16));
    assert_eq!(tiled[..4], [254, 0, 0, 255]);
    assert_eq!(tiled[8 * 4..9 * 4], [0, 181, 0, 255]);
    assert_eq!(tiled[(8 * 16 + 8) * 4..(8 * 16 + 9) * 4], [0, 255, 1, 255]);
}
