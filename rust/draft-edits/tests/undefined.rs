use telegram_draft_edits::fix_undefined_emoji;

fn units(text: &str) -> i64 {
    text.encode_utf16().count() as i64
}

#[test]
fn a_heart_suit_without_entities_becomes_a_red_heart() {
    assert_eq!(fix_undefined_emoji("\u{2665}", &mut []), "\u{2764}\u{fe0f}");
}

#[test]
fn a_heart_inside_a_longer_emoji_is_replaced_once() {
    for (text, wanted) in [
        ("❤\u{200D}🔥", "❤\u{FE0F}\u{200D}🔥"),
        ("a ❤\u{200D}🩹 ❤", "a ❤\u{FE0F}\u{200D}🩹 ❤\u{FE0F}"),
        ("👩\u{200D}❤\u{200D}👨", "👩\u{200D}❤\u{FE0F}\u{200D}👨"),
        ("👩\u{200D}❤\u{200D}💋\u{200D}👨", "👩\u{200D}❤\u{FE0F}\u{200D}💋\u{200D}👨"),
    ] {
        let mut ranges = [(0, units(text))];
        assert_eq!(fix_undefined_emoji(text, &mut ranges), wanted);
        assert_eq!(ranges, [(0, units(wanted))]);
    }
}

#[test]
fn entities_follow_the_replaced_symbols() {
    let text = "a✌b ❤ love ♥ x 1⃣ go ➡ end ✌";
    let wanted = "a✌\u{FE0F}b ❤\u{FE0F} love ❤\u{FE0F} x 1\u{FE0F}⃣ go ➡\u{FE0F} end ✌\u{FE0F}";
    let range = |source: &str, part: &str| {
        let start = units(&source[..source.find(part).expect("the part")]);
        (start, start + units(part))
    };
    let parts = [
        ("a✌b", "a✌\u{FE0F}b"),
        ("✌b ❤", "✌\u{FE0F}b ❤\u{FE0F}"),
        ("love", "love"),
        ("♥ x 1⃣", "❤\u{FE0F} x 1\u{FE0F}⃣"),
        ("go", "go"),
        ("➡ end ✌", "➡\u{FE0F} end ✌\u{FE0F}"),
    ];
    let mut ranges = parts.map(|(before, _)| range(text, before));
    assert_eq!(fix_undefined_emoji(text, &mut ranges), wanted);
    assert_eq!(ranges, parts.map(|(_, after)| range(wanted, after)));
}

#[test]
fn a_selected_symbol_and_one_with_a_mark_stay_as_they_are() {
    for text in ["✌\u{FE0F}", "❤\u{1F3FD}", "1\u{FE0F}\u{20E3}", "☺\u{301}"] {
        let mut ranges = [(0, units(text))];
        assert_eq!(fix_undefined_emoji(text, &mut ranges), text);
        assert_eq!(ranges, [(0, units(text))]);
    }
}

#[test]
fn a_keycap_over_a_digit_of_another_script_keeps_that_digit() {
    for text in ["\u{668}\u{20E3}", "a \u{96E}\u{20E3} \u{FF18}\u{20E3} b"] {
        let mut ranges = [(0, units(text))];
        assert_eq!(fix_undefined_emoji(text, &mut ranges), text);
        assert_eq!(ranges, [(0, units(text))]);
    }
}
