use std::collections::{HashMap, HashSet};

use telegram_emoji_glyphs::{
    OrderingError, bundled, fingerprint, is_emoji_sequence, key, panel, sequences, shortcuts,
    spellings, split, validate,
};

fn named(name: &str, skip_skin_tones: bool) -> Option<String> {
    Some(sequences(&[name], skip_skin_tones).text).filter(|value| !value.is_empty())
}

fn assert_name(name: &str, expected: &str) {
    assert_eq!(named(name, false).as_deref(), Some(expected), "{name}");
}

#[test]
fn glyph_names_build_sequences() {
    assert_name("u1F3C3.0.M", "\u{1F3C3}\u{200D}\u{2642}\u{FE0F}");
    assert_name(
        "u1F3C3.3.W.u27A1",
        "\u{1F3C3}\u{1F3FD}\u{200D}\u{2640}\u{FE0F}\u{200D}\u{27A1}\u{FE0F}",
    );
    assert_name(
        "u1F468_u2695.2",
        "\u{1F468}\u{1F3FC}\u{200D}\u{2695}\u{FE0F}",
    );
    assert_name("u1F1E6_u1F1FA", "\u{1F1E6}\u{1F1FA}");
    assert_name("u0023_u20E3", "#\u{FE0F}\u{20E3}");
    assert_name(
        "u1F9D1_u1F91D_u1F9D1.13",
        "\u{1F9D1}\u{1F3FB}\u{200D}\u{1F91D}\u{200D}\u{1F9D1}\u{1F3FD}",
    );
    for name in ["u1F468.0.u2764.L", "silhouette.u1F9D1.u1F9D1.R", "u1F3FB"] {
        assert_eq!(named(name, false), None, "{name}");
    }
}

#[test]
fn glyph_name_scalar_widths_and_modifier_boundaries() {
    assert_name("u2764", "\u{2764}\u{FE0F}");
    assert_name("u1f600", "😀");
    assert_name("u01F600", "😀");
    assert_name("u1F44D.5", "👍🏿");
    assert_name("u1F468_u1F4BB", "👨‍💻");
    for name in [
        "",
        "u",
        "u123",
        "u0001234",
        "uD800",
        "u110000",
        "u1F468_bad",
        "u1F600.",
        "u1F600..M",
        "u1F44D.6",
        "u1F468_u1F4BB.77",
    ] {
        assert_eq!(named(name, false), None, "{name}");
    }
}

#[test]
fn panel_only_names_skip_unlisted_skin_tones() {
    assert_eq!(
        named("u1F3C3.0.M", true).as_deref(),
        Some("\u{1F3C3}\u{200D}\u{2642}\u{FE0F}")
    );
    for name in ["u1F3C3.3.W.u27A1", "u1F44D.5", "u1F9D1_u1F91D_u1F9D1.13"] {
        assert_eq!(named(name, true), None, "{name}");
    }
    let name = "u1F9D1_u1F91D_u1F9D1.06";
    assert_eq!(named(name, true), named(name, false));
}

#[test]
fn spellings_try_the_ordered_one_first_and_keep_listed_skin_tones() {
    let rows = ["❤️ 😀"];
    let groups = spellings(&rows, &["u2764", "u1F44D.5"], true);
    assert_eq!(groups[0], ["❤️"]);
    assert!(
        groups
            .iter()
            .flatten()
            .all(|value| !value.contains('\u{1F3FF}'))
    );
    let listed = spellings(&["👍🏿"], &["u1F44D.5"], true);
    assert_eq!(listed[0], ["👍🏿"]);
    let unlisted = spellings(&["❤"], &["u2764"], false);
    assert_eq!(unlisted[0], ["❤", "❤️"]);
    assert!(spellings(&rows, &[], false).len() > spellings(&rows, &[], true).len());
}

#[test]
fn key_removes_only_emoji_presentation_selectors() {
    for value in [
        "",
        "😀",
        "👩🏽‍🚀",
        "e\u{301}",
        "\u{FE0E}",
        "\u{FE0F}",
        "1️⃣",
        "🏳️‍🌈",
        "❤️‍🔥\u{FE0F}",
    ] {
        let expected: String = value.chars().filter(|&c| c != '\u{FE0F}').collect();
        assert_eq!(key(value), expected);
    }
}

fn panel_of(rows: [&str; 8], excluded: &str, values: &[&str]) -> [Vec<String>; 8] {
    let rows = rows.map(split);
    let keys: Vec<_> = values.iter().map(|value| key(value).into_owned()).collect();
    let inventory: Vec<_> = keys
        .iter()
        .map(String::as_str)
        .zip(values.iter().copied())
        .collect();
    panel(&rows, &split(excluded), &inventory).map(|row| row.iter().map(|&v| v.into()).collect())
}

#[test]
fn panel_preserves_ordering_spelling_and_sorts_new_sequences_by_scalar() {
    let actual = panel_of(
        ["", "🐦 ❤️", "", "", "", "", "", ""],
        "☀️",
        &["❤", "☀", "🐦‍🔥", "🐦‍⬛", "🐦‍⬛‍🔥", "🐦🏽"],
    );
    assert_eq!(actual[1], ["❤️", "🐦‍⬛", "🐦‍⬛‍🔥", "🐦‍🔥"]);
    assert_eq!(actual.iter().map(Vec::len).sum::<usize>(), 4);
}

#[test]
fn new_sequences_use_the_first_category_even_when_its_listed_glyph_is_missing() {
    let mut values = vec!["🐦‍⬛‍🔥", "🐦‍🚀", "🐦‍⬛", "🐦", "🐦🏽"];
    for _ in 0..2 {
        let actual = panel_of(["", "🐦‍🔥", "", "", "", "🐦‍⬛", "", ""], "🐦‍🚀", &values);
        assert_eq!(actual[1], ["🐦", "🐦‍⬛‍🔥"]);
        assert_eq!(actual[5], ["🐦‍⬛"]);
        assert_eq!(actual.iter().map(Vec::len).sum::<usize>(), 3);
        values.reverse();
    }
}

#[test]
fn unknown_emoji_are_inferred() {
    let actual = panel_of(
        ["😀", "🐦", "🍎", "⚽", "🚗", "💡", "❤️", "🏁"],
        "👪",
        &[
            "😀",
            "🐦",
            "🐦\u{200D}🔥",
            "🫨",
            "🇦🇨",
            "🪇",
            "🛻",
            "👪",
            "🍋\u{200D}🟩",
            "\u{1F44D}\u{1F3FB}",
            "⚽",
        ],
    );
    assert_eq!(actual[0], ["😀", "🫨"]);
    assert_eq!(actual[1], ["🐦", "🐦\u{200D}🔥"]);
    assert_eq!(actual[2], ["🍋\u{200D}🟩"]);
    assert_eq!(actual[3], ["⚽", "🪇"]);
    assert_eq!(actual[4], ["🛻"]);
    assert_eq!(actual[7], ["🇦🇨"]);
    for absent in ["👪", "\u{1F44D}\u{1F3FB}"] {
        assert!(actual.iter().flatten().all(|value| value != absent));
    }
}

#[test]
fn panel_order_does_not_depend_on_the_inventory_order() {
    let (rows, excluded) = bundled();
    let rows: [&str; 8] = rows.try_into().unwrap();
    let mut values: Vec<_> = rows.iter().flat_map(|row| split(row)).collect();
    values.extend(["🐦‍🔥", "🛻"]);
    let first = panel_of(rows, excluded, &values);
    values.reverse();
    assert_eq!(panel_of(rows, excluded, &values), first);
}

fn checked<'a>(rows: &[&'a str], excluded: &'a str) -> Result<(), OrderingError<'a>> {
    let rows: Vec<_> = rows.iter().map(|row| split(row)).collect();
    validate(&rows, &split(excluded))
}

#[test]
fn bundled_ordering_is_valid() {
    let (rows, excluded) = bundled();
    assert_eq!(checked(&rows, excluded), Ok(()));
}

#[test]
fn orderings_with_anything_but_emoji_are_refused() {
    let (bundled, excluded) = bundled();
    let first = |value: &'static str| {
        let mut rows = bundled.clone();
        rows[0] = value;
        checked(&rows, "")
    };
    assert!(!excluded.is_empty());
    assert_eq!(first("😀 hello"), Err(OrderingError::InvalidEmoji("hello")));
    assert_eq!(
        first("😀 \u{202E}😀"),
        Err(OrderingError::InvalidEmoji("\u{202E}😀"))
    );
    assert_eq!(first("😀 1"), Err(OrderingError::InvalidEmoji("1")));
    assert_eq!(first("😀 😀"), Err(OrderingError::Duplicate("😀")));
    assert_eq!(
        checked(&bundled[..7], ""),
        Err(OrderingError::CategoryCount)
    );
    let many = "😀 ".repeat(2001);
    assert_eq!(
        checked(&[many.as_str(); 8], ""),
        Err(OrderingError::TooManyEmoji)
    );
}

#[test]
fn emoji_sequence_rules() {
    assert!(is_emoji_sequence("#\u{FE0F}\u{20E3}"));
    assert!(is_emoji_sequence(
        "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
    ));
    assert!(is_emoji_sequence("👩\u{1F3FD}\u{200D}🚀"));
    assert!(!is_emoji_sequence("\u{200D}😀"));
    assert!(!is_emoji_sequence("😀\n"));
    assert!(!is_emoji_sequence("#"));
    assert!(!is_emoji_sequence(&"😀".repeat(17)));
}

#[test]
fn fingerprint_matches_joined_utf8_hash() {
    fn reference(rows: &[&str], excluded: &str) -> String {
        let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
        let mut feed = |byte: u8| hash = (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3);
        for row in rows {
            row.bytes().for_each(&mut feed);
            feed(b'\n');
        }
        excluded.bytes().for_each(&mut feed);
        format!("{hash:016x}")
    }
    let (rows, excluded) = bundled();
    let custom = ["", "😀 👩🏽‍🚀", "❤️", "", "", "", "", "🇦🇪"];
    for (rows, excluded) in [(rows.as_slice(), excluded), (&custom, "👪 ☀️")] {
        let words: Vec<_> = rows.iter().map(|row| split(row)).collect();
        assert_eq!(
            fingerprint(&words, &split(excluded)),
            reference(rows, excluded)
        );
    }
}

#[test]
fn every_shortcut_is_a_standalone_token() {
    for (alias, _) in shortcuts() {
        assert!(
            alias.encode_utf16().count() >= 2 && !alias.contains(char::is_whitespace),
            "{alias:?}"
        );
    }
}

#[test]
fn every_short_name_gives_an_emoji_as_the_panel_writes_it() {
    let (mut rows, excluded) = bundled();
    rows.push(excluded);
    let panel: HashMap<_, _> = rows
        .into_iter()
        .flat_map(split)
        .map(|emoji| (key(emoji), emoji))
        .collect();
    for (alias, emoji) in shortcuts() {
        let shown = panel.get(&key(&emoji)).copied().unwrap_or_default();
        let is_right = emoji == shown || (!shown.is_empty() && !shown.contains('\u{fe0f}'));
        assert!(is_right, "{alias} {emoji:?} {shown:?}");
    }
}

#[test]
fn every_flag_of_the_panel_has_a_shortcut() {
    let table: HashMap<_, _> = shortcuts().into_iter().collect();
    let flags: HashSet<_> = split(bundled().0[7])
        .into_iter()
        .filter(|flag| {
            flag.chars()
                .all(|c| ('\u{1F1E6}'..='\u{1F1FF}').contains(&c))
        })
        .map(str::to_owned)
        .collect();
    let aliased: HashSet<_> = table
        .iter()
        .filter(|(alias, _)| alias.starts_with(":flag_") && alias.len() == 9)
        .map(|(_, flag)| flag.clone())
        .collect();
    assert_eq!(flags, aliased);
    let value = |alias: &str| table.get(alias).map(String::as_str);
    assert_eq!(
        [
            ":flag_de:",
            ":flag_gb:",
            ":flag_uk:",
            ":flag_zw:",
            ":flag_black:"
        ]
        .map(value),
        [Some("🇩🇪"), Some("🇬🇧"), Some("🇬🇧"), Some("🇿🇼"), Some("🏴")]
    );
    assert_eq!(
        [
            ":clock1:",
            ":clock12:",
            ":clock130:",
            ":clock1230:",
            ":clock13:"
        ]
        .map(value),
        [Some("🕐"), Some("🕛"), Some("🕜"), Some("🕧"), None]
    );
}
