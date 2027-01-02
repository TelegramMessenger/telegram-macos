use telegram_theme_design::{Base, Design, Theme, Tint};

fn bubbles(colors: &[u32]) -> Vec<u32> {
    let theme = Theme { accent: Some(0x0088cc), bubbles: colors, tint: Tint::Soft, colors: &[] };
    Design::new(theme, Base { accent: 0, dark: false, classic: false, tinted: false }).bubbles
}

fn weighted(color: [f64; 3], channel: impl Fn(f64) -> f64) -> f64 {
    0.2126 * channel(color[0]) + 0.7152 * channel(color[1]) + 0.0722 * channel(color[2])
}

fn channels(color: u32) -> [f64; 3] {
    [16, 8, 0].map(|shift| f64::from(color >> shift & 0xff) / 255.0)
}

fn assert_readable(colors: &[u32]) {
    let drawn = bubbles(colors);
    let text = if weighted(channels(drawn[0]), |c| c) > 0.75 { 0.0 } else { 1.0 };
    for pair in drawn.windows(2).chain([&[drawn[0], drawn[0]][..]]) {
        for step in (0..=20).map(|at| f64::from(at) / 20.0) {
            let (a, b) = (channels(pair[0]), channels(pair[1]));
            let mix = [0, 1, 2].map(|i| a[i] + (b[i] - a[i]) * step);
            let light = weighted(mix, |c| if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) });
            let contrast = (f64::max(text, light) + 0.05) / (f64::min(text, light) + 0.05);
            assert!(contrast >= 3.0, "{colors:06x?} drawn {drawn:06x?}: {contrast}");
        }
    }
    assert_eq!(bubbles(&drawn), drawn);
}

#[test]
fn white_text_is_readable_on_lime() {
    assert_readable(&[0x00ff00]);
}

#[test]
fn white_text_is_readable_to_the_pale_end_of_a_gradient() {
    assert_readable(&[0x004080, 0xf0faff]);
}

#[test]
fn black_text_is_readable_to_the_dark_end_of_a_gradient() {
    assert_readable(&[0xf0faff, 0x004080]);
}

#[test]
fn black_text_is_readable_where_a_gradient_dips_between_two_colours() {
    assert_readable(&[0x33ff00, 0x6600ff]);
    assert_readable(&[0xf0faff, 0xc00000, 0x3c3cff]);
}

#[test]
fn readable_colours_stay() {
    for colors in [&[0x007aff][..], &[0x004080, 0x202060], &[0xffffff], &[0xe1ffc7, 0xf0faff], &[0x000000], &[0xffffff, 0x777777, 0x80807f, 0x8e56a7]] {
        assert_eq!(bubbles(colors), colors);
    }
}
