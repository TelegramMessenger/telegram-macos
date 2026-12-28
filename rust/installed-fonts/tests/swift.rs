#![forbid(unsafe_code)]
mod common;

#[test]
fn installed_and_platform_installed_fonts() {
    for line in include_str!("swift.txt").lines() {
        let mut values = line.split_whitespace();
        let seed = values.next().unwrap().parse().unwrap();
        let expected: Vec<i64> = values.map(|s| s.parse().unwrap()).collect();
        assert_eq!(common::answer(seed, None).as_slice(), expected, "seed {seed}");
    }
}

use telegram_installed_fonts::{Catalog, Face, Style};

fn face<'a>(families: &'a [&'a str], styles: &'a [&'a str]) -> Face<'a> {
    Face { families, styles, post_script: &[], true_type: true, has_outlines: true }
}

#[test]
fn all_styles_for_typefaces_but_only_the_first_for_printing() {
    let faces = [
        face(&["Café"], &["Regular", "Bold"]),
        face(&["Cafe\u{301}"], &["Bold\u{301}"]),
        face(&["Café"], &["SemiBold"]),
        face(&["Café"], &["Bold"]),
    ];
    let fonts = Catalog::new(&faces).unwrap();
    assert_eq!(fonts.named("Café"), Some(1));
    assert_eq!(fonts.file(None, &["Cafe\u{301}"], Style::default()), Some(0));
    let bold = Style { bold: true, italic: false };
    assert_eq!(fonts.file(None, &["Café"], bold), Some(3));
    assert_eq!(fonts.covering('👩', &["Café"], bold, |i, _| i != 3), Some(2));
    assert_eq!(fonts.covering('👩', &[], bold, |_, _| false), None);
}

#[test]
fn true_type_outlines_are_only_required_for_printing() {
    let faces = [
        Face { true_type: false, ..face(&["Text"], &[]) },
        Face { has_outlines: false, ..face(&["Emoji B"], &[]) },
        face(&["Emoji A"], &[]),
    ];
    let fonts = Catalog::new(&faces).unwrap();
    let font = fonts.typeface(None, &["Text"], &[], |_| true).unwrap();
    assert_eq!((font.primary, font.emoji), (0, Some(2)));
    assert_eq!(fonts.file(Some("Text"), &["Emoji B"], Style::default()), None);
    assert_eq!(fonts.typeface(Some("AppleColorEmoji"), &["Text"], &[], |i| i == 0), None);
    assert_eq!(fonts.typeface(Some("AppleColorEmoji"), &["Text"], &["Emoji B"], |_| true).unwrap().primary, 1);
}

#[test]
fn ambiguous_emoji_order_stays_with_swift() {
    let faces = [face(&["Emoji éx"], &[]), face(&["Emoji e\u{301}"], &[])];
    assert!(matches!(Catalog::new(&faces), Err(telegram_installed_fonts::Refusal::EmojiNameOrder)));
}

#[test]
fn style_and_emoji_words_need_both_character_boundaries() {
    let faces = [
        face(&["Text"], &["Italic"]),
        face(&["Text"], &["\u{600}Bold Oblique\u{301}"]),
        face(&["Text"], &["Bold\u{301}Bold \u{600}ItalicOblique"]),
        face(&["Text"], &["Bold"]),
        face(&["\u{600}Emoji"], &[]),
        face(&["EMOJI\u{301}"], &[]),
        face(&["EmoJi"], &[]),
    ];
    let fonts = Catalog::new(&faces).unwrap();
    assert_eq!(fonts.named("Text"), Some(1));
    assert_eq!(fonts.covering('A', &[], Style::default(), |_, _| true), Some(1));
    assert_eq!(fonts.file(None, &["Text"], Style { bold: true, italic: true }), Some(2));
    assert_eq!(fonts.typeface(None, &[], &[], |_| true).unwrap().primary, 6);
}

#[test]
fn the_first_standard_match_wins_within_the_first_available_family() {
    let faces = [
        face(&["A"], &["Thin"]),
        face(&["A"], &["Regular"]),
        face(&["A"], &["SemiBold"]),
        face(&["B"], &["Bold"]),
        face(&["A"], &["Bold"]),
        face(&["A"], &["Bold"]),
    ];
    let bold = Style { bold: true, italic: false };
    let choose = |count| Catalog::new(&faces[..count]).unwrap().file(Some("A"), &["B"], bold);
    assert_eq!(choose(1), Some(0));
    assert_eq!(choose(2), Some(1));
    assert_eq!(choose(4), Some(2));
    assert_eq!(choose(6), Some(4));
}

#[test]
fn owned_typeface_catalog_keeps_explicit_order_and_indices() {
    let catalog = {
        let regular = String::from("Émoji A");
        let styled = String::from("Emoji B");
        let names = [regular.as_str()];
        let other_names = [styled.as_str()];
        let faces = [face(&names, &[]), face(&other_names, &["Bold"]), face(&other_names, &[])];
        Catalog::with_emoji_order(&faces, Some(&["Emoji B", "E\u{301}moji A"])).unwrap().into_owned()
    };
    assert_eq!(catalog.named("Émoji A"), Some(0));
    assert_eq!(catalog.named("Emoji B"), Some(2));
    assert_eq!(catalog.emoji_indices(), &[2, 0]);
    assert_eq!(catalog.typeface(Some("AppleColorEmoji"), &[], &[], |i| i != 2).unwrap().primary, 0);
}
