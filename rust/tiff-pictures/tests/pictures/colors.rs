use crate::writer::{Writer, pack_bits, packed};
use crate::{assert_close, opens, pixels, reds, scaled, stops};
use telegram_tiff_pictures::TiffPicture;

fn strip(width: usize, bits: i64, photometric: i64, bytes: &[u8]) -> Writer {
    Writer::new(width, 1, vec![bytes.to_vec()]).samples(bits, 1, photometric)
}

#[test]
fn samples_of_every_depth_in_both_byte_orders() {
    for is_little in [true, false] {
        let words: &[u8] = if is_little {
            &[128, 0, 129, 0, 0xff, 0x7f, 0xff, 0xff]
        } else {
            &[0, 128, 0, 129, 0x7f, 0xff, 0xff, 0xff]
        };
        let cases: [(i64, i64, &[u8], &[u8]); 8] = [
            (1, 1, &[0b1010_0101], &[255, 0, 255, 0, 0, 255, 0, 255]),
            (1, 0, &[0b1010_0101], &[0, 255, 0, 255, 255, 0, 255, 0]),
            (2, 1, &[0b0001_1011], &[0, 85, 170, 255]),
            (4, 1, &[0x01, 0x8f], &[0, 17, 136, 255]),
            (8, 0, &[0, 10, 200], &[255, 245, 55]),
            (12, 1, &[0x00, 0x80, 0x09, 0x80, 0x0f], &[0, 1, 128]),
            (12, 0, &[0x00, 0x0f, 0xff], &[255, 0]),
            (16, 1, words, &[0, 1, 127, 255]),
        ];
        for (bits, photometric, bytes, expected) in cases {
            let file = strip(expected.len(), bits, photometric, bytes).order(is_little).file();
            assert_eq!(reds(&file).as_deref(), Some(expected), "{bits} bits, {photometric}");
        }
    }
}

#[test]
fn a_reversed_bit_order_is_read() {
    let one_row = Writer::new(8, 0, vec![vec![0x17]]).with_all(&[(258, &[1]), (266, &[2]), (257, &[1])]);
    assert_eq!(reds(&one_row.file()), None);
    let reversed = strip(8, 1, 1, &[0x17]).with(266, &[2]);
    assert_eq!(reds(&reversed.file()).unwrap(), [255, 255, 255, 0, 255, 0, 0, 0]);
}

#[test]
fn twelve_bit_rows_start_on_a_byte_boundary() {
    let rows = [[0, 4095, 0, 4095, 0, 2048, 1024, 3072, 0], [4095, 4095, 4095, 0, 0, 0, 0, 2048, 4095]];
    let expected =
        [[0, 255, 0, 255, 255, 0, 128, 255, 64, 191, 0, 255], [255, 255, 255, 255, 0, 0, 0, 255, 0, 128, 255, 255]];
    let bytes = |values: &[u32]| packed(&values.iter().map(|value| (*value, 12)).collect::<Vec<_>>(), false);
    let chunky = Writer::new(3, 2, vec![rows.iter().flat_map(|row| bytes(row)).collect()]).samples(12, 3, 2);
    assert_eq!(pixels(&chunky.file()).unwrap(), expected.concat());
    let plane = |c: usize| rows.iter().flat_map(|row| bytes(&[row[c], row[c + 3], row[c + 6]])).collect();
    let planar = Writer::new(3, 2, (0..3).map(plane).collect()).samples(12, 3, 2).with(284, &[2]).file();
    assert_eq!(pixels(&planar).unwrap(), expected.concat());
    assert!(stops(&planar, 3, 2, 1));
}

#[test]
fn twelve_bit_strips_and_unsupported_combinations() {
    let cells = vec![vec![2, 0xff, 0xf8, 0x00], vec![4, 0x40, 0x08, 0x00, 0xff, 0xf0]];
    let strips = Writer::new(3, 2, cells).samples(12, 1, 1).with(259, &[32773]).with(278, &[1]);
    assert_eq!(reds(&strips.file()).unwrap(), [255, 128, 0, 64, 128, 255]);
    let refused: [&[(u16, &[i64])]; 5] =
        [&[(259, &[5]), (317, &[2])], &[(339, &[2])], &[(262, &[3])], &[(277, &[2]), (338, &[1])], &[(259, &[7])]];
    for fields in refused {
        assert!(!opens(&strip(2, 12, 1, &[0; 3]).with_all(fields).file()), "{fields:?}");
    }
}

#[test]
fn a_picture_looks_the_same_however_its_samples_are_stored() {
    let (width, height) = (7, 5);
    for (samples, photometric) in [(1, 0), (1, 1), (3, 2), (4, 5)] {
        let row = width * samples;
        let values: Vec<u8> = (0..row * height).map(|index| (index * 37 + index / 9) as u8).collect();
        let before = |index: usize| if index % row >= samples { values[index - samples] } else { 0 };
        let differences = values.iter().enumerate().map(|(index, value)| value.wrapping_sub(before(index)));
        let codes = differences.flat_map(|value| [(u32::from(value), 9), (256, 9)]);
        let codes: Vec<_> = [(256, 9)].into_iter().chain(codes).collect();
        let write = |cells, bits| Writer::new(width, height, cells).samples(bits, samples, photometric);
        let plane = |sample: usize| values.iter().skip(sample).step_by(samples).copied().collect();
        let stored = [
            ("packed", write(vec![values.chunks(row).flat_map(pack_bits).collect()], 8).with(259, &[32773])),
            ("predicted", write(vec![packed(&codes, false)], 8).with(259, &[5]).with(317, &[2])),
            ("16 bits", write(vec![values.iter().flat_map(|value| [*value; 2]).collect()], 16)),
            ("planes", write((0..samples).map(plane).collect(), 8).with(284, &[2])),
        ];
        let plain = write(vec![values.clone()], 8).file();
        for (wide, high) in [(7, 5), (3, 2), (1, 1)] {
            let expected = scaled(&plain, wide, high, false);
            assert!(expected.is_some());
            for (name, writer) in &stored {
                assert_eq!(scaled(&writer.file(), wide, high, false), expected, "{name} {samples} {wide}x{high}");
            }
        }
    }
}

#[test]
fn cie_lab_and_icc_lab_give_the_same_colors() {
    let lab = |bits, photometric, cells| Writer::new(2, 1, cells).samples(bits, 3, photometric);
    let found = pixels(&lab(8, 8, vec![vec![128, 226, 45, 200, 213, 240]]).file());
    assert_close(found.clone(), &[82, 132, 32, 255, 14, 216, 222, 255], 1);
    let words = vec![vec![128, 128, 0, 226, 0, 45, 200, 200, 0, 213, 0, 240]];
    let planes = |cells| lab(16, 9, cells).with(284, &[2]).order(false).file();
    for file in [
        lab(8, 9, vec![vec![128, 98, 173, 200, 85, 112]]).file(),
        lab(16, 8, words).file(),
        planes(vec![vec![128, 0, 200, 0], vec![98, 0, 85, 0], vec![173, 0, 112, 0]]),
    ] {
        assert_eq!(pixels(&file), found);
    }
    let white = planes(vec![vec![255, 0, 255, 255], vec![73, 0, 73, 0], vec![112, 0, 112, 0]]);
    let white = pixels(&white).unwrap();
    assert_eq!(white[..4], white[4..]);
}

#[test]
fn lab_requires_three_full_samples_outside_jpeg() {
    for model in [8, 9] {
        for (bits, samples, compression) in [(4, 3, 1), (8, 2, 1), (8, 4, 1), (8, 3, 7)] {
            let writer = Writer::new(1, 1, vec![vec![0; 4]]).samples(bits, samples, model).with(259, &[compression]);
            assert!(!opens(&writer.file()), "{model} {bits} {samples} {compression}");
        }
    }
}

#[test]
fn alpha_is_read_as_on_the_mac() {
    let color = [200, 100, 50, 128];
    let marked = |writer: Writer, extra: &[i64]| if extra.is_empty() { writer } else { writer.with(338, extra) };
    let cases: [(&[i64], [u8; 4]); 4] = [
        (&[1], [128, 100, 50, 128]),
        (&[2], [100, 50, 25, 128]),
        (&[0], [100, 50, 25, 128]),
        (&[], [100, 50, 25, 128]),
    ];
    for (extra, expected) in cases {
        let chunky = marked(Writer::new(1, 1, vec![color.to_vec()]).samples(8, 4, 2), extra).file();
        assert_eq!(pixels(&chunky).unwrap(), expected, "{extra:?}");
        assert!(TiffPicture::new(&chunky, 0).unwrap().has_alpha);
        let planes = Writer::new(1, 1, color.map(|value| vec![value]).to_vec()).samples(8, 4, 2).with(284, &[2]);
        assert_eq!(pixels(&marked(planes, extra).file()).unwrap(), expected, "planes, {extra:?}");
    }
    let several = Writer::new(1, 1, vec![[&color[..], &[9]].concat()]).samples(8, 5, 2);
    assert_eq!(pixels(&several.file()).unwrap(), [200, 100, 50, 255]);
    assert_eq!(pixels(&several.clone().with(338, &[2, 0]).file()).unwrap(), [100, 50, 25, 128]);
    assert_eq!(pixels(&several.with(338, &[2]).file()), None);
    let ink = Writer::new(1, 1, vec![vec![255, 0, 128, 51]]).samples(8, 4, 5);
    assert_eq!(pixels(&ink.file()).unwrap(), [0, 204, 102, 255]);
}

#[test]
fn white_is_zero_is_not_turned_around_next_to_alpha() {
    let plain = Writer::new(1, 1, vec![vec![55, 128]]).samples(8, 2, 0);
    assert_eq!(pixels(&plain.clone().with(338, &[2]).file()).unwrap(), [28, 28, 28, 128]);
    assert_eq!(pixels(&plain.clone().with(338, &[1]).file()).unwrap(), [55, 55, 55, 128]);
    assert_eq!(pixels(&plain.file()).unwrap(), [28, 28, 28, 128]);
}

#[test]
fn a_palette_has_full_colors() {
    let palette = strip(2, 1, 3, &[0x40]).with(320, &[65535, 0, 0, 65535, 0, 0]);
    assert_eq!(pixels(&palette.file()).unwrap(), [255, 0, 0, 255, 0, 255, 0, 255]);
    assert_eq!(pixels(&palette.with(320, &[1 << 20, 0, 0, 65535, 0, 0]).file()), None);
}
