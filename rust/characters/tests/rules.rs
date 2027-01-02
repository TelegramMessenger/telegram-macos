use telegram_characters::{canonical, cluster_end, combining_class, is_same, joins_the_last, joins_the_next};

#[test]
fn texts_that_look_the_same_are_the_same() {
    for (left, right) in [
        ("é", "e\u{301}"),
        ("각", "\u{1100}\u{1161}\u{11A8}"),
        ("가", "\u{1100}\u{1161}"),
        ("a\u{301}\u{323}", "a\u{323}\u{301}"),
        ("ǖ", "u\u{308}\u{304}"),
        ("\u{212A}", "K"),
        ("\u{37E}", ";"),
        ("Å", "\u{212B}"),
        ("\u{105C9}", "\u{105D2}\u{307}"),
        ("\u{105E4}", "\u{105DA}\u{307}"),
        ("\u{113C5}", "\u{113C2}\u{113C2}"),
        ("\u{16D6A}", "\u{16D63}\u{16D67}\u{16D67}"),
        ("йод ёж", "и\u{306}од е\u{308}ж"),
        ("xa\u{301}\u{323}й", "xa\u{323}\u{301}и\u{306}"),
        ("ấ", "a\u{302}\u{301}"),
        ("ấ", "â\u{301}"),
        ("", ""),
    ] {
        assert!(is_same(left, right), "{left:?} {right:?}");
        assert!(is_same(right, left), "{right:?} {left:?}");
    }
    for (left, right) in [
        ("a", "A"),
        ("a", "a\u{301}"),
        ("a\u{301}\u{300}", "a\u{300}\u{301}"),
        ("ﬁ", "fi"),
        ("각", "가"),
        ("й", "и"),
        ("йод", "иод"),
        ("Дмитрий", "Дмитриев"),
        ("Привет", "Приветствие"),
        ("a\u{301}й", "a\u{301}и\u{308}"),
        ("ấ", "ầ"),
        ("", "а"),
    ] {
        assert!(!is_same(left, right), "{left:?} {right:?}");
    }
}

#[test]
fn marks_are_sorted_between_their_letters() {
    assert_eq!(canonical("q\u{307}\u{323}x\u{323}\u{307}"), "q\u{323}\u{307}x\u{323}\u{307}");
}

#[test]
fn long_texts_are_taken_apart_letter_by_letter() {
    let mut seed = 1u32;
    let mut below = |limit: usize| {
        seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (seed >> 16) as usize % limit
    };
    let letters: Vec<char> =
        "a z éộǖёй“\u{2014}你が각가🎉\u{301}\u{323}\u{327}\u{345}\u{5B0}\u{2FA1D}\u{E0101}\u{10FFFF}".chars().collect();
    for _ in 0..20_000 {
        let (count, kinds) = (below(40), 1 + below(letters.len()));
        let text: String = (0..count).map(|_| letters[letters.len() - 1 - below(kinds)]).collect();
        let mut parts: Vec<char> = Vec::new();
        for letter in text.chars() {
            parts.extend(canonical(letter.encode_utf8(&mut [0; 4])).chars());
        }
        for marks in parts.chunk_by_mut(|left, right| combining_class(*left) != 0 && combining_class(*right) != 0) {
            marks.sort_by_key(|mark| combining_class(*mark));
        }
        assert_eq!(canonical(&text), parts.into_iter().collect::<String>(), "{text:?}");
    }
}

#[test]
fn a_character_can_hold_many_letters_of_unicode() {
    for text in ["\r\n", "e\u{301}", "👨‍👩‍👧", "🇰🇿", "각", "\u{600}1", "क्ष"] {
        assert_eq!(cluster_end(text, 0), text.len(), "{text:?}");
    }
    assert_eq!(cluster_end("🇰🇿🇺🇸", 0), 8);
    assert_eq!(cluster_end("ab", 0), 1);
    assert!(joins_the_next('\u{600}') && !joins_the_next('a'));
    assert!(
        joins_the_last('\u{301}') && joins_the_last('\u{200D}') && joins_the_last('\u{903}') && !joins_the_last('a')
    );
}

#[test]
fn unicode_17_conjuncts_stay_whole_at_a_message_boundary() {
    for cluster in [
        "ក្ស",
        "က္က",
        "\u{1a20}\u{1a60}\u{1a20}",
        "\u{1b13}\u{1b44}\u{1b13}",
        "\u{1b8a}\u{1bab}\u{1b8a}",
        "\u{a98f}\u{a9c0}\u{a98f}",
        "\u{abc0}\u{aaf6}\u{abc0}",
        "\u{10a10}\u{10a3f}\u{10a10}",
        "\u{11107}\u{11133}\u{11107}",
        "\u{11392}\u{113d0}\u{11392}",
        "\u{1190c}\u{1193e}\u{1190c}",
        "\u{11a0b}\u{11a47}\u{11a0b}",
        "\u{11a5c}\u{11a99}\u{11a5c}",
        "\u{11f12}\u{11f42}\u{11f12}",
    ] {
        let text = format!("{cluster}!");
        assert_eq!(cluster_end(&text, 0), cluster.len(), "{text:?}");
    }
    assert_eq!(cluster_end("ក្\u{200c}ស", 0), "ក្\u{200c}".len());
    assert_eq!(cluster_end("က\u{103a}က", 0), "က\u{103a}".len());
}

#[test]
fn every_letter_ends_beside_another_unless_it_joins() {
    for letter in '\0'..=char::MAX {
        let text = format!("é{letter}é");
        assert_eq!(cluster_end(&text, 0) == 2, !joins_the_last(letter), "{letter:?}");
        assert_eq!(cluster_end(&text, 2) == text.len() - 2, !joins_the_next(letter), "{letter:?}");
    }
}

#[test]
fn ascii_pairs_next_to_accented_letters() {
    let text = "ab\r\ne\u{301}x";
    assert_eq!(cluster_end(text, 0), 1);
    assert_eq!(cluster_end(text, 1), 2);
    assert_eq!(cluster_end(text, 2), 4);
    assert_eq!(cluster_end(text, 4), 7);
    assert!(!is_same(text, "ac\r\néx"));
    assert!(is_same(text, "ab\r\néx"));
    assert_eq!(telegram_characters::composed(text), "ab\r\néx");
}

#[test]
fn precomposed_nfc_text_is_borrowed_without_changing_edge_cases() {
    use std::borrow::Cow;
    for text in [
        "Привет, мир!",
        "Café naïve résumé über Ångström ёжик йод!",
        "안녕하세요 반갑습니다",
        "Tiếng Việt ế ệ ộ ử",
    ] {
        assert!(matches!(telegram_characters::composed(text), Cow::Borrowed(_)), "{text:?}");
        assert_eq!(telegram_characters::composed(text).as_ref(), text);
    }
    for (input, expected) in [
        ("\u{1100}\u{1161}", "가"),
        ("\u{AC00}\u{11A8}", "각"),
        ("\u{212B}", "Å"),
        ("\u{0344}", "\u{0308}\u{0301}"),
        ("e\u{301}", "é"),
        ("é\u{308}", "é\u{308}"),
        ("e\u{301}\u{327}", "ȩ\u{301}"),
        ("e\u{327}\u{301}", "ȩ\u{301}"),
        ("e\u{E0100}", "e\u{E0100}"),
        ("e\u{E0020}", "e\u{E0020}"),
        ("Привет e\u{301} 끝", "Привет é 끝"),
    ] {
        assert_eq!(telegram_characters::composed(input).as_ref(), expected, "{input:?}");
    }
}
