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
    let fonts = Catalog::new(&faces);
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
    let fonts = Catalog::new(&faces);
    let font = fonts.typeface(None, &["Text"], &[], |_| true).unwrap();
    assert_eq!((font.primary, font.emoji), (0, Some(2)));
    assert_eq!(fonts.file(Some("Text"), &["Emoji B"], Style::default()), None);
    assert_eq!(fonts.typeface(Some("AppleColorEmoji"), &["Text"], &[], |i| i == 0), None);
    assert_eq!(fonts.typeface(Some("AppleColorEmoji"), &["Text"], &["Emoji B"], |_| true).unwrap().primary, 1);
}

#[test]
fn emoji_families_are_taken_in_the_order_of_their_composed_names() {
    let faces = [face(&["Emoji e\u{301}"], &[]), face(&["Emoji f"], &[]), face(&["Emoji éx"], &[])];
    let fonts = Catalog::new(&faces);
    let first = |allowed: &[usize]| fonts.typeface(None, &[], &[], |index| allowed.contains(&index)).unwrap().primary;
    assert_eq!([first(&[0, 1, 2]), first(&[0, 2]), first(&[2])], [1, 0, 2]);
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
    let fonts = Catalog::new(&faces);
    assert_eq!(fonts.named("Text"), Some(1));
    assert_eq!(fonts.covering('A', &[], Style::default(), |index, _| index < 4), Some(1));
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
    let choose = |count| Catalog::new(&faces[..count]).file(Some("A"), &["B"], bold);
    assert_eq!(choose(1), Some(0));
    assert_eq!(choose(2), Some(1));
    assert_eq!(choose(4), Some(2));
    assert_eq!(choose(6), Some(4));
}

#[test]
fn a_borrowed_letter_keeps_the_weight_of_the_text() {
    let faces = [
        face(&["Georgian Black"], &["Black", "Regular"]),
        face(&["Georgian"], &["Bold"]),
        face(&["Georgian"], &["Regular"]),
        face(&["Gothic Semibold"], &["Semibold", "Regular"]),
        face(&["Text"], &["Italic"]),
        face(&["Text"], &["Bold Italic"]),
    ];
    let fonts = Catalog::new(&faces);
    let letter = |bold, italic, skipped| {
        fonts.covering('ა', &["Text"], Style { bold, italic }, |index, _| index < 4 && index != skipped)
    };
    assert_eq!([letter(false, false, 4), letter(true, false, 4)], [Some(2), Some(1)]);
    assert_eq!([letter(false, true, 4), letter(true, true, 4)], [Some(2), Some(1)]);
    assert_eq!([letter(false, true, 2), letter(true, true, 1)], [Some(0), Some(2)]);
}

#[test]
fn an_owned_catalog_keeps_its_order_and_indices() {
    let catalog = {
        let regular = String::from("Émile Emoji");
        let styled = String::from("Emoji B");
        let names = [regular.as_str()];
        let other_names = [styled.as_str()];
        let faces = [face(&names, &[]), face(&other_names, &["Bold"]), face(&other_names, &[])];
        Catalog::new(&faces).into_owned()
    };
    assert_eq!(catalog.named("Émile Emoji"), Some(0));
    assert_eq!(catalog.named("Emoji B"), Some(2));
    let primary = |taken: usize| catalog.typeface(Some("AppleColorEmoji"), &[], &[], |i| i != taken).unwrap().primary;
    assert_eq!([primary(0), primary(2)], [2, 0]);
}
