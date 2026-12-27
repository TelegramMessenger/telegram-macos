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
    assert_eq!(theme.link.0, 0xd19600);
    assert_eq!(theme.panel_accent.0, 0xd19601);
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
