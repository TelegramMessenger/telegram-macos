use crate::profile::{P3, SRGB, linear_gray, rgb};
use crate::writer::{Writer, float, floats, lzw, pack_bits, predicted_floats, zlib};
use crate::{assert_close, pixels, reds};

fn picture(width: usize, bits: i64, samples: usize, photometric: i64, values: &[f32]) -> Writer {
    Writer::new(width, 1, vec![floats(values, bits)]).floats(bits, samples, photometric)
}

fn assert_pixels(writer: &Writer, expected: &[u8]) {
    assert_eq!(pixels(&writer.file()).as_deref(), Some(expected), "{:?}", writer.fields);
}

#[test]
fn halves_and_singles_are_read_in_both_byte_orders_and_every_compression() {
    let (nan, infinity) = (f32::NAN, f32::INFINITY);
    let curve = [0.0, 0.001, 0.0031308, 0.01, 0.05, 0.1, 0.18, 0.5, 0.73, 1.0, 1.5, -0.5, nan, infinity, -infinity];
    let expected = [0, 3, 10, 25, 63, 89, 118, 188, 222, 255, 255, 0, 0, 255, 0];
    let values: Vec<f32> = curve.iter().flat_map(|value| [*value; 3]).collect();
    for is_little in [true, false] {
        for bits in [32, 16] {
            let raw: Vec<u8> = values.iter().flat_map(|value| float(*value, bits, is_little)).collect();
            let predicted = predicted_floats(&values, bits, 3);
            let cases = [
                (1, 1, raw.clone()),
                (32773, 1, pack_bits(&raw)),
                (5, 1, lzw(&raw)),
                (8, 1, zlib(&raw)),
                (5, 3, lzw(&predicted)),
                (8, 3, zlib(&predicted)),
                (32946, 3, zlib(&predicted)),
            ];
            for (compression, predictor, cell) in cases {
                let writer = Writer::new(curve.len(), 1, vec![cell]).floats(bits, 3, 2).order(is_little);
                let file = writer.with(259, &[compression]).with(317, &[predictor]).file();
                assert_eq!(reds(&file).unwrap(), expected, "{bits} bits, {compression} {predictor} {is_little}");
            }
        }
    }
}

#[test]
fn the_smallest_and_special_halves_are_read() {
    let values: [u16; 10] = [0x0000, 0x8000, 0x0001, 0x03ff, 0x0400, 0x3800, 0x3c00, 0x7c00, 0xfc00, 0x7e00];
    let cell = values.iter().flat_map(|value| [value.to_le_bytes(); 3].concat()).collect();
    let writer = Writer::new(values.len(), 1, vec![cell]).floats(16, 3, 2);
    assert_eq!(reds(&writer.file()).unwrap(), [0, 0, 0, 0, 0, 188, 255, 255, 0, 0]);
}

#[test]
fn floats_have_alpha() {
    let (nan, infinity) = (f32::NAN, f32::INFINITY);
    for bits in [32, 16] {
        let plain = picture(1, bits, 4, 2, &[0.8, 0.4, 0.2, 0.5]);
        assert_pixels(&plain.with(338, &[2]), &[116, 85, 62, 128]);
        let multiplied = picture(2, bits, 4, 2, &[0.4, 0.2, 0.1, 0.5, 0.8, 0.4, 0.2, 0.5]);
        assert_pixels(&multiplied.with(338, &[1]), &[116, 85, 62, 128, 128, 116, 85, 128]);
        let edges = [0.75, 0.5, 0.25, 1.5, 0.75, 0.5, 0.25, infinity, 0.5, 0.5, 0.5, -0.5, 0.5, 0.5, 0.5, nan];
        let expected = [225, 188, 137, 255, 225, 188, 137, 255, 0, 0, 0, 0, 0, 0, 0, 0];
        assert_pixels(&picture(4, bits, 4, 2, &edges).with(338, &[1]), &expected);
    }
}

#[test]
fn floats_are_read_as_gray_ink_and_with_one_format() {
    for bits in [32, 16] {
        assert_pixels(&picture(1, bits, 3, 2, &[0.5, 0.18, 0.0]).with(339, &[3]), &[188, 118, 0, 255]);
        let gray = [0, 64, 128, 191, 255].map(|level| [level, level, level, 255]).concat();
        assert_pixels(&picture(5, bits, 1, 1, &[0.0, 0.25, 0.5, 0.75, 1.0]), &gray);
        let white = [255, 127, 0].map(|level| [level, level, level, 255]).concat();
        assert_pixels(&picture(3, bits, 1, 0, &[0.0, 0.5, 1.0]), &white);
        assert_pixels(&picture(1, bits, 2, 0, &[0.2, 0.5]).with(338, &[2]), &[26, 26, 26, 128]);
        let multiplied = picture(2, bits, 2, 1, &[0.4, 0.5, 0.8, 0.5]).with(338, &[1]);
        assert_pixels(&multiplied, &[102, 102, 102, 128, 128, 128, 128, 128]);
        assert_pixels(&picture(1, bits, 4, 5, &[1.0, 0.0, 0.5, 0.2]), &[0, 204, 102, 255]);
    }
}

#[test]
fn floats_are_read_from_planes_and_tiles() {
    for bits in [32, 16] {
        let planes = [[0.1, 0.5, 0.9], [0.2, 0.4, 0.8], [0.3, 0.6, 0.7]];
        let cells = planes.iter().map(|plane| zlib(&predicted_floats(plane, bits, 1))).collect();
        let planar = Writer::new(3, 1, cells).floats(bits, 3, 2);
        let planar = planar.with_all(&[(259, &[8]), (284, &[2]), (317, &[3])]);
        assert_pixels(&planar, &[89, 124, 149, 255, 188, 170, 203, 255, 243, 231, 218, 255]);
        let color = |x: usize, y: usize| [(x % 19) as f32 / 18.0, (y % 17) as f32 / 16.0, 0.5];
        let tile = |index: usize| {
            let (left, top) = (index % 2 * 16, index / 2 * 16);
            let row = |y| (left..left + 16).flat_map(|x| color(x, y)).collect::<Vec<_>>();
            zlib(&(top..top + 16).flat_map(|y| predicted_floats(&row(y), bits, 3)).collect::<Vec<_>>())
        };
        let tiled = Writer::new(19, 17, (0..4).map(tile).collect()).floats(bits, 3, 2);
        let tiled = tiled.with(259, &[8]).with(317, &[3]).tiles(16, 16);
        let flat: Vec<f32> = (0..17).flat_map(|y| (0..19).flat_map(move |x| color(x, y))).collect();
        let flat = Writer::new(19, 17, vec![floats(&flat, bits)]).floats(bits, 3, 2);
        assert_pixels(&tiled, &pixels(&flat.file()).unwrap());
    }
}

#[test]
fn floats_follow_their_profile() {
    let srgb = picture(2, 32, 3, 2, &[0.05, 0.18, 0.5, 0.8, 0.4, 0.2]).with(34675, &rgb(SRGB));
    assert_close(pixels(&srgb.file()), &[13, 46, 128, 255, 204, 102, 51, 255], 1);
    let p3 = picture(1, 32, 4, 2, &[0.4, 0.2, 0.1, 0.5]).with(338, &[1]).with(34675, &rgb(P3));
    assert_close(pixels(&p3.file()), &[110, 47, 16, 128], 1);
    let gray = picture(3, 32, 1, 1, &[0.0, 0.18, 0.5]).with(34675, &linear_gray());
    assert_pixels(&gray, &[0, 0, 0, 255, 118, 118, 118, 255, 188, 188, 188, 255]);
    let multiplied = picture(2, 32, 2, 1, &[0.25, 0.5, 0.09, 0.5]).with(338, &[1]).with(34675, &linear_gray());
    assert_pixels(&multiplied, &[94, 94, 94, 128, 59, 59, 59, 128]);
}
