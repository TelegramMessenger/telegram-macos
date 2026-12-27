#![forbid(unsafe_code)]

use std::borrow::Cow;
use telegram_pixel_buffer::{Format, Layout, Overlay};

fn bytes(s: &str) -> Vec<u8> {
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn swift_pictures_and_both_overlays() {
    let records = include_str!("swift.txt");
    assert_eq!(records.lines().count(), 37);
    for (i, line) in records.lines().enumerate() {
        let fields: Vec<_> = line.split_ascii_whitespace().collect();
        let [format, w, h, row, offset, opaque, opacity, input, pixels, dim, mask] = fields[..] else { panic!() };
        let format = match format {
            "rgba8" => Format::Rgba8,
            "bgra8" => Format::Bgra8,
            "rgba16" => Format::Rgba16,
            "float" => Format::Rgba16Float,
            _ => panic!(),
        };
        let layout = Layout {
            width: w.parse().unwrap(),
            height: h.parse().unwrap(),
            bytes_per_row: row.parse().unwrap(),
            offset: offset.parse().unwrap(),
            opaque: opaque == "1",
            format,
        };
        let data = bytes(input);
        let expected = (pixels != "-").then(|| bytes(pixels));
        assert_eq!(layout.pixels(&data).as_deref(), expected.as_deref(), "pixels {i}");
        for (as_mask, answer) in [(false, dim), (true, mask)] {
            let expected = match answer {
                "-" => None,
                "original" => Some(Overlay::Original),
                hex => Some(Overlay::Rgba(bytes(hex))),
            };
            assert_eq!(layout.black_overlay(&data, opacity.parse().unwrap(), as_mask), expected, "mask={as_mask} {i}");
        }
    }
}

fn rgba(width: usize, height: usize) -> Layout {
    Layout { width, height, bytes_per_row: width * 4, offset: 0, opaque: false, format: Format::Rgba8 }
}

#[test]
fn packed_rgba_borrows_just_the_requested_region() {
    let data = [1, 2, 3, 10, 20, 30, 40, 50, 60, 70, 80, 4, 5];
    let layout = Layout { offset: 3, ..rgba(2, 1) };
    let Some(Cow::Borrowed(pixels)) = layout.pixels(&data) else { panic!() };
    assert!(std::ptr::eq(pixels, &data[3..11]));
    assert_eq!(layout.black_overlay(&data, 0.0, false), Some(Overlay::Original));
}

#[test]
fn last_pixel_after_a_full_swift_batch() {
    let layout = rgba(5, 3277);
    let mut data = vec![0; 16_385 * 4];
    *data.last_mut().unwrap() = 12;
    let Some(Overlay::Rgba(shaded)) = layout.black_overlay(&data, 1.0 - 90.0 / 100.0, false) else { panic!() };
    assert_eq!(shaded[3], 26);
    let Some(Overlay::Rgba(mask)) = layout.black_overlay(&data, 1.0, true) else { panic!() };
    assert_eq!(mask.len(), data.len());
    assert_eq!(&mask[mask.len() - 8..], &[0, 0, 0, 255, 0, 0, 0, 243]);
}

#[test]
fn every_coverage_and_opacity() {
    let layout = rgba(256, 1);
    let data: Vec<u8> = (0..=255).flat_map(|a| [a, a / 2, a / 3, a]).collect();
    let scaled = |x: u32, y: u32| (f64::from(x * y) / 255.0).round() as u32;
    for alpha in 0..=255u32 {
        let opacity = f64::from(alpha) / 255.0;
        let Some(Overlay::Rgba(mask)) = layout.black_overlay(&data, opacity, true) else { panic!() };
        let shaded = layout.black_overlay(&data, opacity, false).unwrap();
        let shade = match shaded {
            Overlay::Original if alpha == 0 => &data,
            Overlay::Rgba(ref output) => output,
            _ => panic!(),
        };
        for a in 0..=255u32 {
            let i = a as usize * 4;
            let fill = if alpha == 255 { a * a / 255 } else { scaled(a, scaled(a, alpha)) };
            assert_eq!(mask[i..i + 4], [0, 0, 0, (255 - a + fill) as u8]);
            let dim = |value| scaled(value, 255 - alpha) as u8;
            assert_eq!(shade[i..i + 4], [dim(a), dim(a / 2), dim(a / 3), alpha as u8 + dim(a)]);
        }
    }
}
