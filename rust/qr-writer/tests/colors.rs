use telegram_qr_writer::{Palette, blend, ink, oklab, pastel, swatch};

fn near(got: &[f64], expected: &[f64], name: &str) {
    assert_eq!(got.len(), expected.len(), "{name}");
    assert!(got.iter().zip(expected).all(|(a, b)| (a - b).abs() < 1e-6), "{name}: {got:?} is not {expected:?}");
}

#[test]
fn qr_studio_colors_match_swift() {
    let records = include_str!("colors.txt");
    assert_eq!(records.lines().count(), 30);
    for line in records.lines() {
        let fields: Vec<_> = line.split_whitespace().collect();
        let values = |fields: &[&str]| -> Vec<f64> {
            fields.iter().map(|word| f64::from_bits(u64::from_str_radix(word, 16).unwrap())).collect()
        };
        match fields[0] {
            "color" => {
                let v = values(&fields[1..]);
                let rgb = v[..3].try_into().unwrap();
                near(&oklab(rgb), &v[3..6], line);
                near(&ink(rgb), &v[6..9], line);
                near(&pastel(rgb), &v[9..], line);
            }
            "blend" => {
                let v = values(&fields[1..]);
                near(&blend(v[..3].try_into().unwrap(), v[3..6].try_into().unwrap(), v[6]), &v[7..], line);
            }
            "palette" => {
                let count = fields[1].parse::<usize>().unwrap();
                let (words, rest) = fields[2..].split_at(count);
                let words: Vec<_> = words.iter().map(|word| u32::from_str_radix(word, 16).unwrap()).collect();
                let palette = match *words {
                    [center, edge] => Palette::profile(center, edge),
                    [center, edge, pattern, text] => Palette::backdrop(center, edge, pattern, text),
                    _ => panic!("{line}"),
                };
                let v = values(&rest[..30]);
                near(palette.colors.as_flattened(), &v[..27], line);
                near(&palette.ink, &v[27..], line);
                let side = rest[30].parse().unwrap();
                let pixels = swatch(v[..27].as_chunks().0.try_into().unwrap(), side).unwrap();
                let digest = pixels
                    .iter()
                    .fold(0xcbf29ce484222325_u64, |sum, &v| (sum ^ u64::from(v)).wrapping_mul(0x100000001b3));
                assert_eq!(digest, rest[31].parse().unwrap(), "side {side}");
            }
            _ => panic!("{line}"),
        }
    }
}

#[test]
fn ink_is_dark_and_keeps_the_hue() {
    for rgb in [[1., 0.76, 0.42], [0.59, 0.38, 0.83], [0., 1., 0.], [1.; 3]] {
        let ink = ink(rgb);
        let ([_, a, b], [_, c, d]) = (oklab(rgb), oklab(ink));
        let [r, g, blue] = ink.map(|c| if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) });
        assert!(0.2126 * r + 0.7152 * g + 0.0722 * blue < 0.2001, "{rgb:?}");
        assert!((a * d - b * c).abs() < 1e-3, "{rgb:?}");
    }
}

#[test]
fn unusual_colors_and_sides() {
    assert_eq!(pastel([f64::NAN, 0.5, 1.]), [0.8; 3]);
    assert_eq!(pastel([0.3; 3]), [0.8; 3]);
    let colors = [[0.5; 3]; 9];
    assert!(swatch(&colors, 0).is_none());
    assert!(swatch(&colors, 1).is_none());
    assert!(swatch(&colors, usize::MAX).is_none());
    assert_eq!(swatch(&[[f64::NAN; 3]; 9], 4).unwrap()[20..24], [0, 0, 0, 255]);
    assert_eq!(swatch(&[[-1., 0.5, 2.]; 9], 4).unwrap()[20..24], [0, 127, 255, 255]);
}

#[test]
fn studio_blend_keeps_both_rgb_endpoints() {
    let first = [0x96, 0x62, 0xd4];
    let last = [0x1e, 0x7e, 0x66];
    let rgb = |color: [u8; 3]| color.map(|c| f64::from(c) / 255.);
    for (fraction, expected) in [(0., first), (1., last)] {
        let mixed = blend(rgb(first), rgb(last), fraction);
        assert_eq!(mixed.map(|c| (c * 255.).round() as u8), expected);
    }
}

#[test]
fn studio_swatch_has_clear_corners_and_the_middle_palette_color() {
    let palette = Palette::backdrop(0x363738, 0x0e0f0f, 0x6c6868, 0x8c8f91);
    let side = 33;
    let pixels = swatch(&palette.colors, side).unwrap();
    assert_eq!(pixels.len(), side * side * 4);
    assert_eq!(pixels[3], 0);
    assert_eq!(pixels[pixels.len() - 1], 0);
    let center = ((side / 2) * side + side / 2) * 4;
    assert_eq!(pixels[center + 3], 255);
    for (channel, expected) in palette.colors[4].iter().enumerate() {
        assert!((f64::from(pixels[center + channel]) / 255. - expected).abs() <= 0.02);
    }
}
