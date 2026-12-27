use telegram_characters::{canonical, cluster_end, extends_the_last, is_same, joins_the_last, joins_the_next};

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
        ("\u{113C5}", "\u{113C2}\u{113C2}"),
        ("\u{16D6A}", "\u{16D63}\u{16D67}\u{16D67}"),
        ("", ""),
    ] {
        assert!(is_same(left, right), "{left:?} {right:?}");
        assert!(is_same(right, left), "{right:?} {left:?}");
    }
    for (left, right) in
        [("a", "A"), ("a", "a\u{301}"), ("a\u{301}\u{300}", "a\u{300}\u{301}"), ("ﬁ", "fi"), ("각", "가")]
    {
        assert!(!is_same(left, right), "{left:?} {right:?}");
    }
}

#[test]
fn marks_are_sorted_between_their_letters() {
    assert_eq!(canonical("q\u{307}\u{323}x\u{323}\u{307}"), "q\u{323}\u{307}x\u{323}\u{307}");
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
    assert!(['\u{301}', '\u{FE0F}', '\u{1F3FD}'].iter().all(|&letter| extends_the_last(letter)));
    assert!(!['\u{200D}', '\u{903}', 'a'].iter().any(|&letter| extends_the_last(letter)));
}
