use telegram_theme_design::{Base, Design, Theme, Tint};

const BASE: Base = Base { accent: 0xffee00, dark: false, classic: false, tinted: false };
const DARK: Base = Base { dark: true, ..BASE };

fn design(accent: u32, tint: Tint, base: Base) -> Design<'static> {
    Design::new(Theme { accent: Some(accent), bubbles: &[], tint, colors: &[] }, base)
}

fn chosen(bubbles: &[u32]) -> Vec<u32> {
    let theme = Theme { accent: Some(0x00aaff), bubbles, tint: Tint::Soft, colors: &[] };
    Design::new(theme, BASE).bubbles
}

fn samples() -> impl Iterator<Item = u32> {
    const LEVELS: [u32; 6] = [0, 51, 102, 153, 204, 255];
    (0..216).map(|at| LEVELS[at / 36] << 16 | LEVELS[at / 6 % 6] << 8 | LEVELS[at % 6])
}

fn contrast(first: u32, second: u32) -> f64 {
    let light = |color: u32| {
        [(16, 0.2126), (8, 0.7152), (0, 0.0722)].iter().fold(0.0, |sum, &(shift, weight)| {
            let value = f64::from(color >> shift & 0xff) / 255.0;
            sum + weight * if value <= 0.04045 { value / 12.92 } else { ((value + 0.055) / 1.055).powf(2.4) }
        })
    };
    let (a, b) = (light(first), light(second));
    (a.max(b) + 0.05) / (a.min(b) + 0.05)
}

#[test]
fn a_light_theme_uses_the_adjusted_accent_for_bubbles_and_gradient() {
    let light = design(0x00aaff, Tint::Soft, BASE);
    assert_eq!(light.accent, 0x0094e0);
    assert_eq!(light.bubbles, [0x008bc0, 0x1670c4]);
    assert_eq!(light.wallpaper(), [0xceeff7, 0xb9def3, 0xcfe4fc, 0xc4d0f4]);
    assert_eq!(design(0x00aaff, Tint::Neutral, BASE).wallpaper(), [0xdaecf0, 0xc7dbe7, 0xd7e3f0, 0xc9d1e5]);
}

#[test]
fn any_accent_stays_readable_on_its_background() {
    for sample in samples() {
        assert!(contrast(design(sample, Tint::Soft, BASE).accent, 0xffffff) > 3.0, "{sample:06x}");
        assert!(contrast(design(sample, Tint::Soft, DARK).accent, 0x18222d) > 4.0, "{sample:06x}");
    }
}

#[test]
fn white_text_stays_readable_on_bubbles() {
    for sample in samples() {
        let light = design(sample, Tint::Soft, BASE).bubbles;
        let dark = design(sample, Tint::Soft, DARK).bubbles;
        assert_eq!([light.len(), dark.len()], [2, 2]);
        assert!(light.iter().all(|&bubble| contrast(bubble, 0xffffff) > 3.5), "{sample:06x}");
        assert!(dark.iter().all(|&bubble| contrast(bubble, 0xffffff) > 6.0), "{sample:06x}");
        let own = chosen(&[sample]);
        assert_eq!(own.len(), 1);
        assert!(own == [sample] || contrast(own[0], 0xffffff) > 3.5, "{sample:06x}");
    }
}

#[test]
fn the_wallpaper_has_four_stops_that_keep_text_readable() {
    for tint in [Tint::Neutral, Tint::Soft, Tint::Rich] {
        for sample in samples() {
            let light = design(sample, tint, BASE).wallpaper();
            let dark = design(sample, tint, DARK).wallpaper();
            assert!(light.iter().all(|&stop| contrast(stop, 0) > 12.0), "{sample:06x}");
            assert!(dark.iter().all(|&stop| contrast(stop, 0xffffff) > 12.0), "{sample:06x}");
        }
    }
}

#[test]
fn black_white_and_gray_accents_stay_gray() {
    for (accent, light, dark) in
        [(0x000000, 0x5d5d5d, 0x929292), (0xffffff, 0x8c8c8c, 0xcacaca), (0x808080, 0x808080, 0x929292)]
    {
        assert_eq!(design(accent, Tint::Soft, BASE).accent, light);
        assert_eq!(design(accent, Tint::Soft, DARK).accent, dark);
        assert_eq!(design(accent, Tint::Rich, BASE).wallpaper(), [0xe8e8e8, 0xd7d7d7, 0xe1e1e1, 0xd1d1d1]);
        assert_eq!(design(accent, Tint::Rich, DARK).wallpaper(), [0x2e2e2e, 0x1f1f1f, 0x292929, 0x181818]);
    }
}

#[test]
fn invalid_colours_are_ignored_or_clamped() {
    let high = design(0xff00aaff, Tint::Soft, BASE);
    assert_eq!(high.accent, 0x0094e0);
    assert_eq!(high.wallpaper(), design(0x00aaff, Tint::Soft, BASE).wallpaper());
    for value in [f64::NEG_INFINITY, -0.5, 1.5, f64::INFINITY] {
        assert_eq!(design(0x00aaff, Tint::Soft, BASE).text("", &[("gray", Some([value, value, value, 1.0]))]), "");
    }
    assert_eq!(design(0x00aaff, Tint::Soft, BASE).text("", &[]), "");
}
