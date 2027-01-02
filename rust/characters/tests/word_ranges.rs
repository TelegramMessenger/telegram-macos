use telegram_characters::{cloud_words, search_tokens, word_ranges};

fn units(s: &str) -> Vec<u16> {
    s.encode_utf16().collect()
}

#[test]
fn words_keep_their_utf16_offsets_and_search_splits_names() {
    let text = units("👩🏽‍💻 Hi 1,000.50 it’s Ελληνικά");
    assert_eq!(word_ranges(&text, 8..text.len()).unwrap(), [8..10, 11..19, 20..24, 25..33]);
    assert_eq!(search_tokens(&text).unwrap(), [8..10, 11..19, 20..24, 25..33]);
    let text = units("x_1.2 a:b c.d");
    assert_eq!(word_ranges(&text, 0..text.len()).unwrap(), [0..5, 6..7, 8..9, 10..13]);
    assert_eq!(search_tokens(&text).unwrap(), [0..1, 2..3, 4..5, 6..7, 8..9, 10..11, 12..13]);
    assert_eq!(search_tokens(&units("a\u{301}.e")).unwrap(), [0..2, 3..4]);
}

#[test]
fn quotes_join_letters_or_digits_in_context() {
    let text = units("א\"ב אב' אב'1");
    assert_eq!(word_ranges(&text, 0..text.len()).unwrap(), [0..3, 4..7, 8..11, 11..12]);
    assert_eq!(search_tokens(&units("1'2 3.14")).unwrap(), [0..3, 4..8]);
    assert_eq!(search_tokens(&units("Ａ１Ｂ\r\n🇵🇱 hi")).unwrap(), [0..3, 10..12]);
}

#[test]
fn transcripts_keep_pauses_and_the_order_of_rounding() {
    let text = units("one two six");
    let timed = cloud_words(&text, &[(0, 0), (7, 1000), (7, 1600), (11, 2000)]).unwrap();
    let actual: Vec<_> = timed.into_iter().map(|w| (w.range, w.start, w.end)).collect();
    assert_eq!(actual, [(0..3, 0.0, 0.5), (4..7, 0.5, 1.0), (8..11, 1.6, 2.0)]);
    let timed = cloud_words(&text, &[(0, 0), (3, 471), (7, 942), (11, 1413)]).unwrap();
    assert_eq!(timed[0].end.to_bits(), 4602156401615871933);
    assert_eq!(timed[1].start.to_bits(), 4602156401615871934);
    let timed = cloud_words(&text, &[(0, 0), (3, 500), (7, 400), (11, 900)]).unwrap();
    assert_eq!(timed.len(), 2);
    assert_eq!((timed[1].range.clone(), timed[1].start), (8..11, 0.5));
    assert!(cloud_words(&text, &[(0, 0), (7, 1000), (6, 2000)]).unwrap().is_empty());
}

#[test]
fn unsupported_input_never_returns_a_partial_list() {
    for text in [units("one ภาษาไทย"), units("one 设置"), units("one ｶﾀｶﾅ"), vec![97, 32, 0xd800], vec![0xdc00]]
    {
        assert!(word_ranges(&text, 0..text.len()).is_none());
        assert!(search_tokens(&text).is_none());
        assert!(cloud_words(&text, &[(0, 0), (text.len() as i32, 100)]).is_none());
    }
    assert!(word_ranges(&units("💬"), 1..2).is_none());
    assert!(word_ranges(&units("a"), 0..2).is_none());
    for text in [
        vec![b'a' as u16, b'.' as u16, 0xd800],
        vec![b'a' as u16, b'.' as u16, 0xdc00],
        units("a_\u{301}"),
        units("a.\u{301}"),
        units("a.\u{200d}"),
        units("a\u{200d}b"),
    ] {
        assert!(word_ranges(&text, 0..text.len()).is_none());
        assert!(search_tokens(&text).is_none());
    }
}

#[test]
fn separators_and_scripts_match_word_boundaries() {
    assert_eq!(search_tokens(&units("_.a a_.b a._b _a a_ 1_2 1.2")).unwrap(), [
        2..3, 4..5, 7..8, 9..10, 12..13, 15..16, 17..18, 20..23, 24..27,
    ]);
    assert_eq!(search_tokens(&units("a\u{301}_b a's \u{200d}hi")).unwrap(), [0..2, 3..4, 5..8, 10..12]);
    let cyr = units("Привет, мир! Пример_имени.ру 123.");
    assert_eq!(word_ranges(&cyr, 0..cyr.len()).unwrap(), [0..6, 8..11, 13..28, 29..32]);
    assert_eq!(search_tokens(&cyr).unwrap(), [0..6, 8..11, 13..19, 20..25, 26..28, 29..32]);
    assert_eq!(word_ranges(&units("a   b"), 0..5).unwrap(), [0..1, 4..5]);
    assert_eq!(word_ranges(&[], 0..0).unwrap(), []);
    assert_eq!(search_tokens(&[]).unwrap(), []);
}
