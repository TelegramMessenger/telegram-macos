#![forbid(unsafe_code)]

use telegram_picture_filters::{AdjustmentFilter, PictureAdjustments, Rect};

const ROW: [u8; 16] = [40, 90, 200, 255, 220, 180, 60, 255, 15, 12, 30, 255, 64, 32, 16, 128];

fn adjusted(bytes: &[u8], width: usize, edit: impl FnOnce(&mut PictureAdjustments)) -> Option<Vec<u8>> {
    let height = bytes.len() / 4 / width;
    let mut values = PictureAdjustments::default();
    edit(&mut values);
    if values.is_neutral() {
        return Some(bytes.to_vec());
    }
    let filter = AdjustmentFilter::new(Rect::new(0.0, 0.0, width as f64, height as f64), values)?;
    let mut out = bytes.to_vec();
    assert!(filter.apply_rgba(&mut out, width, height, width * 4));
    Some(out)
}

#[test]
fn every_tool_matches_the_core_image_kernel() {
    type Case = (&'static str, [u8; 16], fn(&mut PictureAdjustments));
    let cases: [Case; 10] = [
        ("shadows", [40, 90, 200, 255, 220, 180, 60, 255, 30, 24, 61, 255, 67, 34, 17, 128], |v| v.shadows = 0.8),
        ("highlights", [44, 93, 201, 255, 223, 186, 76, 255, 15, 12, 30, 255, 64, 32, 16, 128], |v| v.highlights = 0.6),
        ("contrast", [58, 98, 185, 255, 201, 169, 74, 255, 39, 36, 50, 255, 64, 39, 26, 128], |v| v.contrast = -0.7),
        ("fade", [57, 96, 195, 255, 212, 177, 71, 255, 41, 39, 50, 255, 65, 37, 26, 128], |v| v.fade = 0.5),
        ("saturation", [10, 92, 255, 255, 245, 180, 0, 255, 16, 11, 40, 255, 81, 28, 2, 128], |v| v.saturation = 0.6),
        ("exposure", [55, 117, 226, 255, 240, 210, 81, 255, 21, 17, 41, 255, 80, 43, 22, 128], |v| v.exposure = 0.4),
        ("warmth", [63, 102, 197, 255, 241, 191, 57, 255, 20, 14, 29, 255, 75, 38, 14, 128], |v| v.warmth = 0.9),
        ("vignette", [28, 74, 188, 255, 220, 179, 59, 255, 15, 12, 29, 255, 56, 25, 11, 128], |v| v.vignette = 1.0),
        ("shadows tint", [48, 102, 199, 255, 220, 180, 86, 255, 26, 46, 67, 255, 65, 41, 34, 128], |v| {
            v.shadows_tint = 0.5;
            v.shadows_color = [0.2, 0.6, 0.8];
        }),
        ("highlights tint", [40, 89, 176, 255, 216, 167, 60, 255, 15, 12, 30, 255, 64, 32, 16, 128], |v| {
            v.highlights_tint = 0.5;
            v.highlights_color = [0.9, 0.5, 0.3];
        }),
    ];
    for (name, expected, edit) in cases {
        let out = adjusted(&ROW, 4, edit).unwrap();
        for (part, wanted) in out.iter().zip(expected.iter()) {
            assert!((i32::from(*part) - i32::from(*wanted)).abs() <= 1, "{name}: {part} vs {wanted}");
        }
    }
}

#[test]
fn translucent_colors_are_adjusted_as_the_opaque_ones() {
    let opaque = [200u8, 100, 50, 255];
    let clear = [80u8, 40, 20, 102];
    let edits: [fn(&mut PictureAdjustments); 4] =
        [|v| v.warmth = 1.0, |v| v.fade = -1.0, |v| v.contrast = 0.8, |v| v.exposure = 0.7];
    for edit in edits {
        let solid = adjusted(&opaque, 1, edit).unwrap();
        let veiled = adjusted(&clear, 1, edit).unwrap();
        assert_ne!(solid, opaque);
        assert_eq!(veiled[3], 102);
        for channel in 0..3 {
            assert!((f64::from(veiled[channel]) - f64::from(solid[channel]) * 0.4).abs() <= 1.0);
        }
    }
    assert_eq!(adjusted(&[0, 0, 0, 0], 1, |v| v.fade = 1.0).unwrap(), vec![0, 0, 0, 0]);
}

#[test]
fn neutral_amounts_keep_every_byte() {
    assert_eq!(adjusted(&ROW, 4, |_| {}).unwrap(), ROW);
    assert_eq!(
        adjusted(&ROW, 4, |v| {
            v.warmth = 0.005;
            v.vignette = -0.005;
            v.shadows_color = [1.0, 0.0, 0.0];
        })
        .unwrap(),
        ROW
    );
}

#[test]
fn amounts_outside_the_range_are_limited_and_non_finite_ones_draw_nothing() {
    let [beyond, most] = [50.0, 1.0].map(|exposure| adjusted(&ROW, 4, |v| v.exposure = exposure).unwrap());
    assert_eq!(beyond, most);
    for broken in [f64::NAN, f64::INFINITY] {
        assert!(adjusted(&ROW, 4, |v| v.fade = broken).is_none());
    }
}

#[test]
fn vignette_follows_the_frame_and_not_its_position() {
    let mut flat = Vec::with_capacity(45 * 4);
    for _ in 0..45 {
        flat.extend_from_slice(&[180, 180, 180, 255]);
    }
    let result = adjusted(&flat, 9, |v| v.vignette = 1.0).unwrap();
    let level = |x: usize, y: usize| result[(y * 9 + x) * 4];
    assert_eq!(level(4, 2), 180);
    assert!(level(0, 0) < 140);
    assert_eq!([level(8, 0), level(0, 4), level(8, 4)], [level(0, 0); 3]);

    let mut values = PictureAdjustments::default();
    values.vignette = 1.0;
    let moved = AdjustmentFilter::new(Rect::new(70.0, -30.0, 9.0, 5.0), values).unwrap();
    let mut moved_out = flat.clone();
    assert!(moved.apply_rgba(&mut moved_out, 9, 5, 36));
    assert_eq!(moved_out, result);
}

#[test]
fn a_whole_picture_is_the_same_as_pixel_by_pixel() {
    let (width, height) = (251_usize, 263_usize);
    let extent = Rect { x: -2.5, y: 4.0, width: 240.0, height: 263.0 };
    let mut seed = 7_u32;
    let source: Vec<u8> = (0..width * height)
        .flat_map(|index| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            let [_, r, g, b] = seed.to_be_bytes();
            if index % 3 == 0 { [r / 64, g / 64, b / 64, 255] } else { [r, g, b, 255] }
        })
        .collect();
    for amount in [1.0, 0.63, 0.2, -0.2, -0.63, -1.0] {
        for tool in 0..=10 {
            let of = |index: usize| if tool == index || tool == 10 { amount } else { 0.0 };
            let values = PictureAdjustments {
                shadows: of(0),
                highlights: of(1),
                contrast: of(2),
                fade: of(3),
                saturation: of(4),
                exposure: of(5),
                warmth: of(6),
                vignette: of(7),
                shadows_tint: of(8).abs(),
                highlights_tint: of(9).abs(),
                shadows_color: [0.9, 0.3, 0.2],
                highlights_color: [0.2, 0.5, 0.95],
            };
            let filter = AdjustmentFilter::new(extent, values).unwrap();
            let mut pixels = source.clone();
            assert!(filter.apply_rgba(&mut pixels, width, height, width * 4));
            for (index, (found, from)) in pixels.chunks_exact(4).zip(source.chunks_exact(4)).enumerate() {
                let x = extent.x + (index % width) as f64 + 0.5;
                let y = extent.y + height as f64 - (index / width) as f64 - 0.5;
                let ink = [from[0], from[1], from[2], 255].map(|byte| f32::from(byte) / 255.0);
                let expected = filter.apply(ink, x, y).map(|c| (c * 255.0).clamp(0.0, 255.0).round() as u8);
                assert_eq!(found, expected, "{from:?} {tool} {amount}");
            }
        }
    }
}
