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
