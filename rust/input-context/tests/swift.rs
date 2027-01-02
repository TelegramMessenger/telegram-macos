mod line;

#[test]
fn an_emoji_selected_at_the_start_can_be_replaced() {
    use telegram_input_context::{Found, SWAP_EMOJI, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    for emoji in ["😀", "❤️", "👍🏻"] {
        let text = format!("{emoji} привет");
        let range = 0..emoji.len();
        assert_eq!(
            query_at(&text, range.clone(), false, &platform),
            Some(Found { kinds: SWAP_EMOJI, range, query: None }),
            "{emoji}"
        );
        assert!(query_at(&text, 0..0, false, &platform).is_none());
    }
    assert!(query_at("😀 привет", 0..1, false, &platform).is_none());
    assert!(query_at("a 😀", 0..1, false, &platform).is_none());
    assert!(query_at("/start", 0..1, false, &platform).is_none());
}

#[test]
fn inline_request_keeps_the_byte_range_after_a_standalone_space() {
    use telegram_input_context::{CONTEXT_REQUEST, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let request = |text: &str| query_at(text, 0..0, true, &platform).filter(|r| r.kinds == CONTEXT_REQUEST);
    let text = "@bot_2 слово";
    let r = request(text).unwrap();
    assert_eq!(r.range, 1..6);
    assert_eq!(r.query, Some(7..text.len()));
    assert!(request("@ query").is_none());
    assert!(request("@bot \u{301}query").is_none());
}

#[test]
fn every_recorded_answer_of_swift() {
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let recorded = include_str!("swift.txt");
    for case in recorded.lines() {
        let (request, expected) = case.split_once('\t').unwrap_or((case, ""));
        assert_eq!(line::answer(request, 0, &platform), expected, "{request}");
    }
    assert!(recorded.lines().count() > 100);
}

#[test]
fn command_names_require_a_boundary_after_the_caret() {
    use telegram_input_context::{COMMAND, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let command = |text: &str, at| query_at(text, at..at, false, &platform).filter(|r| r.kinds == COMMAND);
    assert_eq!(command("/abc_2 next", 6).unwrap().range, 1..6);
    assert_eq!(command("/", 1).unwrap().range, 1..1);
    assert!(command("/abc_2", 5).is_none());
    assert!(command("/a\u{301}", 2).is_none());
}

#[test]
fn the_part_alternation_mark_needs_emoji_presentation_for_suggestions() {
    use telegram_input_context::{Found, STICKERS, SWAP_EMOJI, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let query = |text: &str| query_at(text, text.len()..text.len(), true, &platform);
    let emoji = "〽️";
    assert_eq!(query(emoji), Some(Found { kinds: SWAP_EMOJI | STICKERS, range: 0..emoji.len(), query: None }));
    for text in ["〽", "〽\u{fe0e}"] {
        assert_eq!(query(text), None);
    }
}

#[test]
fn hand_gestures_with_a_skin_tone_offer_emoji_and_stickers() {
    use telegram_input_context::{Found, STICKERS, SWAP_EMOJI, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let query = |text: &str| query_at(text, text.len()..text.len(), true, &platform);
    for hand in ['☝', '✌', '✍'] {
        for tone in '🏻'..='🏿' {
            let emoji = format!("{hand}{tone}");
            assert_eq!(
                query(&emoji),
                Some(Found { kinds: SWAP_EMOJI | STICKERS, range: 0..emoji.len(), query: None }),
                "{emoji}"
            );
        }
    }
    let text = "سلام ✌🏽";
    assert_eq!(query(text), Some(Found { kinds: SWAP_EMOJI, range: "سلام ".len()..text.len(), query: None }));
    for text in ["✌", "✍", "☝", "©🏽", "1🏽"] {
        assert_eq!(query(text).map_or(0, |r| r.kinds & (SWAP_EMOJI | STICKERS)), 0, "{text}");
    }
}

#[test]
fn copied_keycaps_trigger_emoji_suggestions_with_or_without_the_selector() {
    use telegram_input_context::{Found, STICKERS, SWAP_EMOJI, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let query = |text: &str| query_at(text, text.len()..text.len(), true, &platform);
    for key in "#*0123456789".chars() {
        for selector in ["", "\u{fe0f}"] {
            let emoji = format!("{key}{selector}\u{20e3}");
            assert_eq!(
                query(&emoji),
                Some(Found { kinds: SWAP_EMOJI | STICKERS, range: 0..emoji.len(), query: None }),
                "{emoji:?}"
            );
        }
    }
    let prefix = "看 ";
    let sentence = format!("{prefix}1\u{20e3}");
    assert_eq!(query(&sentence), Some(Found { kinds: SWAP_EMOJI, range: prefix.len()..sentence.len(), query: None }));
    for input in ["#", "*", "0", "A\u{20e3}", "1\u{20e2}", "1\u{fe0e}\u{20e3}"] {
        let emoji_flags = query(input).map_or(0, |r| r.kinds & (SWAP_EMOJI | STICKERS));
        assert_eq!(emoji_flags, 0, "{input:?}");
    }
}

#[test]
fn a_long_name_or_hashtag_keeps_its_suggestions() {
    use telegram_input_context::{EMOJI_FAST, HASHTAG, MENTION, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let query = |text: &str| query_at(text, text.len()..text.len(), false, &platform);
    let reach = |sign: &str, letter: &str, count: usize| {
        let text = format!("hi {sign}{}", letter.repeat(count));
        query(&text).map(|found| (found.kinds, text[found.range].chars().count()))
    };
    for count in [19, 20, 32, 63, 64] {
        assert_eq!(reach("@", "a", count), Some((MENTION, count)), "{count}");
        for letter in ["a", "ж", "中"] {
            assert_eq!(reach("#", letter, count), Some((HASHTAG, count)), "{count} {letter}");
        }
    }
    assert_eq!(reach("@", "a", 65), None);
    assert_eq!(reach("#", "ж", 65), None);
    let word = "a".repeat(40);
    assert_eq!(query(&word).map(|found| (found.kinds, found.range)), Some((EMOJI_FAST, 19..40)));
    assert_eq!(query(&format!(":{word}")), None);
    assert_eq!(query(&format!("@{word}😀{word}")), None);
    assert_eq!(query(&format!("mail@{word}")), None);
}

#[test]
fn a_name_or_hashtag_at_the_start_keeps_its_suggestions_before_punctuation() {
    use telegram_input_context::{HASHTAG, MENTION, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let query = |text: &str, at| query_at(text, at..at, true, &platform).map(|found| (found.kinds, found.range));
    for next in [",", ".", "!", "?", ":", ")", "”", "…", "—", "，", "。", "、", "،", "؟", "😀"] {
        for start in ["", "hi "] {
            let at = start.len() + 3;
            let name = start.len() + 1..at;
            assert_eq!(query(&format!("{start}@jo{next} hello"), at), Some((MENTION, name.clone())), "{start:?} {next}");
            assert_eq!(query(&format!("{start}#jo{next} hello"), at), Some((HASHTAG, name)), "{start:?} {next}");
        }
    }
    for text in ["@john", "#john", "@jo_hn", "#joжук", "@jo1", ":jo, hello", "/jo, hello"] {
        assert_eq!(query(text, 3), None, "{text}");
    }
}

#[test]
fn a_catalan_hashtag_keeps_its_suggestions_after_the_middle_dot() {
    use telegram_input_context::{HASHTAG, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let query = |text: &str| query_at(text, text.len()..text.len(), true, &platform);
    for start in ["", "hola "] {
        for tag in ["col·", "col·l", "col·lecció", "paral·lel"] {
            let text = format!("{start}#{tag}");
            let found = query(&text).map(|found| (found.kinds, &text[found.range]));
            assert_eq!(found, Some((HASHTAG, tag)), "{text}");
        }
    }
    for text in ["@col·lecció", "hola @col·l", ":col·l", "col·lecció", "/col·l", "a#col·l", "#col•l", "·"] {
        assert_eq!(query(text), None, "{text}");
    }
    assert_eq!(query_at("#col·lecció", 4..4, true, &platform), None);
}

#[test]
fn chat_interface_input_context_cases_match_swift() {
    use telegram_input_context::{
        COMMAND, CONTEXT_REQUEST, EMOJI, EMOJI_FAST, HASHTAG, MENTION, STICKERS, SWAP_EMOJI, query_at,
    };
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let utf16_byte = |text: &str, units: usize| -> usize {
        let mut left = units;
        for (at, character) in text.char_indices() {
            if left == 0 {
                return at;
            }
            match left.checked_sub(character.len_utf16()) {
                Some(rest) => left = rest,
                None => return at + 1,
            }
        }
        text.len()
    };
    let long_a = format!("@{}", "a".repeat(65));
    let exact_a = format!("@{}", "a".repeat(64));
    for (text, cursor, include_context) in [
        ("", 0, true),
        ("@alice", 0, true),
        ("😀", 1, true),
        ("@ foo", 5, true),
        ("@gif-bot cats", 13, true),
        ("@gif cats", 9, false),
        ("/starthello", 6, true),
        ("hi /start", 9, true),
        ("/start@bot", 10, true),
        ("foo@bar", 7, true),
        ("foo#bar", 7, true),
        ("foo:bar", 7, true),
        ("hi : ", 4, true),
        ("@alicebob", 6, true),
        ("#newsflash", 5, true),
        (":smileface", 6, true),
        ("hello @a-b", 10, true),
        (long_a.as_str(), 66, true),
        ("1", 1, true),
        ("hello world", 11, true),
        ("hello1", 6, true),
        ("snake_case", 10, true),
        ("john_doe@mail_ru", 16, true),
        ("/start@my_bot", 13, true),
        (":thumbs_up", 10, true),
        ("hi :_", 5, true),
    ] {
        let at = utf16_byte(text, cursor);
        assert_eq!(query_at(text, at..at, include_context, &platform), None, "{text}");
    }
    let x_emoji_a = query_at("x😀a", utf16_byte("x😀a", 3)..utf16_byte("x😀a", 4), false, &platform);
    assert_eq!(
        x_emoji_a,
        Some(telegram_input_context::Found { kinds: SWAP_EMOJI, range: 1..5, query: None })
    );
    for (text, start, end) in [("😀word", 2, 6), ("😀👍 ok", 2, 7)] {
        let range = utf16_byte(text, start)..utf16_byte(text, end);
        assert_eq!(
            query_at(text, range, false, &platform),
            Some(telegram_input_context::Found { kinds: SWAP_EMOJI | STICKERS, range: 0..4, query: None }),
            "{text}"
        );
    }
    let cases: [(&str, Option<(usize, usize)>, bool, &str, u8, Option<&str>); 43] = [
        ("@gif cats", None, true, "gif", CONTEXT_REQUEST, Some("cats")),
        ("@Bot_123 ", None, true, "Bot_123", CONTEXT_REQUEST, Some("")),
        ("@gif @alice", None, false, "alice", MENTION, None),
        ("@alice bob", Some((6, 6)), false, "alice", MENTION, None),
        ("@alice bob", Some((6, 6)), true, "alice", CONTEXT_REQUEST, Some("bob")),
        ("/", Some((1, 1)), true, "", COMMAND, None),
        ("/start", Some((6, 6)), true, "start", COMMAND, None),
        ("/cmd_123", Some((8, 8)), true, "cmd_123", COMMAND, None),
        ("/start hello", Some((6, 6)), true, "start", COMMAND, None),
        ("@", Some((1, 1)), true, "", MENTION, None),
        ("@alice", Some((6, 6)), true, "alice", MENTION, None),
        ("hello @alice", Some((12, 12)), true, "alice", MENTION, None),
        ("hello\n@alice", Some((12, 12)), true, "alice", MENTION, None),
        ("hello @alicebob", Some((12, 12)), true, "alice", MENTION, None),
        (exact_a.as_str(), None, true, &exact_a[1..], MENTION, None),
        ("@john_", None, true, "john_", MENTION, None),
        ("hello @_john_smith", None, true, "_john_smith", MENTION, None),
        ("#", Some((1, 1)), true, "", HASHTAG, None),
        ("#black_friday", None, true, "black_friday", HASHTAG, None),
        ("#news", Some((5, 5)), true, "news", HASHTAG, None),
        ("#news bob", Some((5, 5)), true, "news", HASHTAG, None),
        ("hi #news123", Some((11, 11)), true, "news123", HASHTAG, None),
        ("#привет", Some((7, 7)), true, "привет", HASHTAG, None),
        (":", Some((1, 1)), true, "", EMOJI, None),
        (":smile", Some((6, 6)), true, "smile", EMOJI, None),
        ("hi :", Some((4, 4)), true, "", EMOJI, None),
        ("hi :smile", Some((9, 9)), true, "smile", EMOJI, None),
        ("hi :a ", Some((4, 4)), true, "", EMOJI, None),
        ("hi @j😀 ok", Some((5, 10)), false, "j", MENTION, None),
        ("x😀a", Some((1, 3)), false, "😀", SWAP_EMOJI, None),
        ("x😀a", Some((3, 3)), false, "😀", SWAP_EMOJI, None),
        ("hi 😀 there", Some((3, 5)), true, "😀", SWAP_EMOJI, None),
        ("😀", None, true, "😀", SWAP_EMOJI | STICKERS, None),
        ("hi 😀", None, true, "😀", SWAP_EMOJI, None),
        ("👍🏻", None, true, "👍🏻", SWAP_EMOJI | STICKERS, None),
        ("❤️", None, true, "❤️", SWAP_EMOJI | STICKERS, None),
        ("👨‍👩‍👧", None, true, "👨‍👩‍👧", SWAP_EMOJI | STICKERS, None),
        ("a", None, true, "a", EMOJI_FAST, None),
        ("happy", None, true, "happy", EMOJI_FAST, None),
        ("привет", None, true, "привет", EMOJI_FAST, None),
        ("é", None, true, "é", EMOJI_FAST, None),
        ("e\u{0301}", None, true, "e\u{0301}", EMOJI_FAST, None),
        ("abcdefghijklmnopqrstuvwxyz", None, true, "fghijklmnopqrstuvwxyz", EMOJI_FAST, None),
    ];
    for (text, selection, include_context, expected_query, expected_types, expected_rest) in cases {
        let end = text.encode_utf16().count();
        let (start, stop) = selection.unwrap_or((end, end));
        let range = utf16_byte(text, start)..utf16_byte(text, stop);
        let found = query_at(text, range, include_context, &platform);
        assert_eq!(found.as_ref().map(|item| &text[item.range.clone()]), Some(expected_query), "{text}");
        assert_eq!(found.as_ref().map(|item| item.kinds), Some(expected_types), "{text}");
        assert_eq!(
            found.as_ref().and_then(|item| item.query.clone()).map(|query| &text[query]),
            expected_rest,
            "{text}"
        );
    }
}
