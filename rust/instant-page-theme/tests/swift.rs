mod common;
use telegram_instant_page_theme::*;

#[test]
fn recorded_swift_answers() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 400);
    for line in answers.lines() {
        let (seed, expected) = line.split_once(' ').unwrap();
        assert_eq!(common::answer(seed.parse().unwrap()), expected, "seed {seed}");
    }
}

#[test]
fn sepia_link_and_panel_accent_are_distinct() {
    let theme = reader::<common::Ink>(Kind::Sepia, true);
    assert_eq!(theme.link.0, 0xa87200);
    assert_eq!(theme.panel_accent.0, 0xa87201);
    assert_eq!(theme.overlay, theme.background);
    assert_eq!(theme.checklist_border, theme.table_border);
    assert!(theme.text.iter().all(|a| a.style == Style::Serif));
}

#[test]
fn heading_uses_the_already_rounded_subheader() {
    let t = reader::<common::Ink>(Kind::Light, false).scaled(1.1, false);
    assert_eq!(t.heading(i32::MIN, true), t.attributes(Category::Header, true));
    assert_eq!(t.heading(2, false).size, 20.);
    assert_eq!(t.heading(3, false).size, 18.);
    assert_eq!(t.heading(i32::MAX, true), t.heading(6, true));
    assert_eq!(t.heading(6, true).weight, Weight::Medium);
    assert!(t.heading(6, true).underline);
}

fn contrast(first: u32, second: u32) -> f64 {
    let light = |color: u32| {
        let linear = |shift: u32| {
            let channel = f64::from(color >> shift & 0xff) / 255.0;
            if channel <= 0.04045 { channel / 12.92 } else { ((channel + 0.055) / 1.055).powf(2.4) }
        };
        0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    };
    let (a, b) = (light(first), light(second));
    (a.max(b) + 0.05) / (a.min(b) + 0.05)
}

#[test]
fn the_grey_of_captions_is_readable_on_the_gray_page() {
    let theme = reader::<common::Ink>(Kind::Gray, false);
    for grey in [theme.text[Category::Caption as usize].color, theme.text[Category::Credit as usize].color, theme.panel_secondary] {
        let ratio = contrast(grey.0, theme.background.0);
        assert!(ratio >= 3.0, "{:06x} on {:06x}: {ratio}", grey.0, theme.background.0);
    }
}

#[test]
fn the_link_is_readable_on_the_sepia_page_and_its_code() {
    let theme = reader::<common::Ink>(Kind::Sepia, false);
    for background in [theme.background, theme.code, theme.panel_highlight] {
        for link in [theme.link, theme.panel_accent] {
            let ratio = contrast(link.0, background.0);
            assert!(ratio >= 3.0, "{:06x} on {:06x}: {ratio}", link.0, background.0);
        }
    }
}
