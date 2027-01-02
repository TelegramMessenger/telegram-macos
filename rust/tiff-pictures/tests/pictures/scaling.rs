use crate::writer::{Writer, predicted_floats, zlib};
use crate::{first_channel, pixels, reds, scaled, stops};
use telegram_tiff_pictures::TiffPicture;

type Resolution = (usize, usize, [i64; 2], [i64; 2], i64, Option<(f64, f64)>);
type Scaling<'a> = (usize, &'a [u8], usize, usize, &'a [u8]);

#[test]
fn unequal_resolution_changes_the_size_as_on_the_mac() {
    let cases: [Resolution; 10] = [
        (1728, 1100, [204, 1], [98, 1], 2, Some((1304.04, 1728.0))),
        (1728, 1100, [204, 1], [196, 1], 1, Some((1728.0, 1144.9))),
        (1728, 1100, [98, 1], [204, 1], 2, Some((1728.0, 528.43))),
        (1728, 1100, [204, 1], [98, 1], 3, Some((1304.86, 1728.0))),
        (200, 300, [14, 10], [1, 1], 2, Some((142.86, 300.0))),
        (200, 300, [72, 1], [100, 1], 2, Some((277.78, 300.0))),
        (200, 300, [9, 10], [1, 1], 2, None),
        (200, 300, [204, 1], [98, 0], 2, None),
        (200, 300, [0, 1], [98, 1], 2, None),
        (200, 300, [72, 1], [144, 2], 2, None),
    ];
    for (width, height, x, y, unit, expected) in cases {
        let writer = Writer::new(width, height, vec![Vec::new()]).with(258, &[1]);
        let file = writer.with_all(&[(282, &x), (283, &y), (296, &[unit])]).file();
        let size = TiffPicture::new(&file, 0).unwrap().corrected_size();
        assert_eq!(size.is_some(), expected.is_some(), "{x:?} {y:?}");
        if let (Some(size), Some(expected)) = (size, expected) {
            assert!((size.0 - expected.0).abs() <= 0.01, "{size:?} is not {expected:?}");
            assert!((size.1 - expected.1).abs() <= 0.01, "{size:?} is not {expected:?}");
        }
    }
}

#[test]
fn a_side_grows_by_repeating_and_shrinks_by_the_mean() {
    let cases: [Scaling; 3] = [
        (4, &[0, 100, 200, 40], 4, 2, &[0, 100, 200, 40, 0, 100, 200, 40]),
        (1, &[0, 100, 200, 40], 4, 2, &[50, 50, 50, 50, 120, 120, 120, 120]),
        (4, &[0, 0, 0, 0, 160, 160, 160, 160], 1, 4, &[0, 40, 120, 160]),
    ];
    for (columns, values, width, height, expected) in cases {
        let found = scaled(&Writer::gray(columns, values).file(), width, height, false).map(first_channel);
        assert_eq!(found.as_deref(), Some(expected));
    }
}

#[test]
fn pictures_are_turned_after_scaling() {
    let turned = [
        [1, 2, 3, 4, 5, 6],
        [3, 2, 1, 6, 5, 4],
        [6, 5, 4, 3, 2, 1],
        [4, 5, 6, 1, 2, 3],
        [1, 4, 2, 5, 3, 6],
        [4, 1, 5, 2, 6, 3],
        [6, 3, 5, 2, 4, 1],
        [3, 6, 2, 5, 1, 4],
    ];
    for (orientation, expected) in (1..).zip(turned) {
        let file = Writer::gray(3, &[1, 2, 3, 4, 5, 6]).with(274, &[orientation]).file();
        assert_eq!(TiffPicture::new(&file, 0).unwrap().orientation, orientation as usize);
        assert_eq!(scaled(&file, 3, 2, true).map(first_channel).unwrap(), expected);
        assert_eq!(reds(&file).unwrap(), [1, 2, 3, 4, 5, 6]);
    }
    let unknown = Writer::gray(1, &[1]).with(274, &[9]).file();
    assert_eq!(TiffPicture::new(&unknown, 0).unwrap().orientation, 1);
}

#[test]
fn a_smaller_picture_has_the_mean_of_every_part() {
    let values: Vec<u8> = (0..37 * 23).map(|index| (index * index / 7) as u8).collect();
    let file = Writer::gray(37, &values).file();
    for (width, height) in [(1, 1), (10, 6), (36, 22), (37, 5), (19, 23)] {
        let mut expected = Vec::new();
        for y in 0..height {
            for x in 0..width {
                let rows = y * 23 / height..(y + 1) * 23 / height;
                let columns = x * 37 / width..(x + 1) * 37 / width;
                let count = rows.len() * columns.len();
                let part = rows.flat_map(|row| &values[row * 37..][columns.clone()]);
                expected.push((part.map(|value| usize::from(*value)).sum::<usize>() / count) as u8);
            }
        }
        assert_eq!(scaled(&file, width, height, false).map(first_channel), Some(expected), "{width}x{height}");
    }
    assert_eq!(scaled(&file, 38, 23, false), None);
}

fn turned_floats() -> Vec<u8> {
    let rows: [[f32; 12]; 2] =
        [[1., 0., 0., 1., 0., 0., 0., 1., 0., 0., 1., 0.], [0., 0., 1., 0., 0., 1., 1., 1., 1., 1., 1., 1.]];
    let cell = zlib(&rows.map(|row| predicted_floats(&row, 32, 3)).concat());
    let writer = Writer::new(4, 2, vec![cell]).floats(32, 3, 2);
    writer.with_all(&[(259, &[8]), (274, &[6]), (317, &[3])]).file()
}

fn turned_ycbcr() -> Vec<u8> {
    let cell = vec![76, 76, 76, 76, 85, 255, 150, 150, 150, 150, 44, 21];
    Writer::new(4, 2, vec![cell]).samples(8, 3, 6).with(274, &[6]).with(530, &[2, 2]).file()
}

#[test]
fn floats_and_ycbcr_are_scaled_and_turned() {
    let floats = [0, 0, 255, 255, 255, 0, 0, 255, 255, 255, 255, 255, 0, 255, 0, 255];
    assert_eq!(scaled(&turned_floats(), 2, 2, true).unwrap(), floats);
    assert_eq!(scaled(&turned_ycbcr(), 2, 1, true).unwrap(), [254, 0, 0, 255, 0, 255, 1, 255]);
}

#[test]
fn floats_and_ycbcr_stop_when_asked() {
    for file in [turned_floats(), turned_ycbcr()] {
        assert!(stops(&file, 4, 2, 1));
    }
}

#[test]
fn a_missing_strip_of_ycbcr_is_black() {
    let cells = vec![zlib(&[76, 85, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0]), Vec::new()];
    let writer = Writer::new(4, 2, cells).samples(8, 3, 6);
    let file = writer.with_all(&[(259, &[8]), (278, &[1]), (317, &[2]), (530, &[1, 1])]).file();
    assert_eq!(pixels(&file).unwrap()[16..32], [0, 0, 0, 255].repeat(4));
}

#[test]
fn size_and_turn_reject_invalid_target_dimensions() {
    let file = Writer::gray(3, &[10, 20, 30, 40, 50, 60]).with(274, &[6]).file();
    assert_eq!(reds(&file).as_deref(), Some(&[10, 20, 30, 40, 50, 60][..]));
    assert_eq!(scaled(&file, 3, 2, true).map(first_channel).as_deref(), Some(&[40, 10, 50, 20, 60, 30][..]));
    assert_eq!(scaled(&file, 1, 2, false).map(first_channel).as_deref(), Some(&[20, 50][..]));
    for (width, height) in [(0, 2), (3, 0), (4, 2), (3, 65537), (65536, 65536)] {
        assert_eq!(scaled(&file, width, height, false), None, "{width}x{height}");
    }
}
