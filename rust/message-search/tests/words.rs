use telegram_message_search::{Batch, Message, Search, words};

#[test]
fn words_across_separators_of_different_widths() {
    for separator in [",", "¡", "—", "🙂", "🥝.. "] {
        let text = format!("a{separator}Я{separator}猫{separator}9");
        assert!(words(&text).eq(["a", "Я", "猫", "9"]));
        assert!(words(&format!("{separator}{text}{separator}")).eq(["a", "Я", "猫", "9"]));
        assert_eq!(words(separator).next(), None);
    }
}

#[test]
fn musical_notes_do_not_shift_words_in_stats_or_ranked_search() {
    let text = "𝅘𝅥𝅮 piano lesson piano";
    let messages = [Message { text: 0..text.len(), ..Message::default() }];
    let batch = Batch::new(text, &messages).unwrap();
    let stats = batch.analytics(0..=1, 10, 10);
    assert_eq!(stats.total_words, 3);
    assert_eq!(stats.top_words, [("piano".to_owned(), 2), ("lesson".to_owned(), 1)]);
    let page = batch.search(&Search { query: "𝅘𝅥𝅮 piano lesson", ..Search::default() });
    assert_eq!(page.terms, ["lesson", "piano"]);
    assert_eq!(page.hits[0].terms, [0, 1]);
}

#[test]
fn ranked_search_keeps_the_word_after_an_emoji_presentation_selector() {
    for query in ["❤️coffee", "☕️coffee", "♥\u{fe0e}coffee", "❤️ coffee"] {
        let messages = [Message { text: 0..query.len(), ..Message::default() }];
        let batch = Batch::new(query, &messages).unwrap();
        let page = batch.search(&Search { query, ..Search::default() });
        assert_eq!(page.hits.len(), 1, "{query}");
        assert_eq!(page.terms, ["coffee"]);
        assert_eq!(page.hits[0].snippet, query);
    }
    let plain = "coffee coffee";
    let decorated = "❤️coffee ❤️coffee";
    let text = format!("{plain}{decorated}");
    let messages = [
        Message { text: 0..plain.len(), ..Message::default() },
        Message { text: plain.len()..text.len(), ..Message::default() },
    ];
    let page = Batch::new(&text, &messages).unwrap().search(&Search { query: "coffee", ..Search::default() });
    assert_eq!(page.hits[0].score, page.hits[1].score);

    let query = "1️⃣ café";
    let messages = [Message { text: 0..query.len(), ..Message::default() }];
    let page = Batch::new(query, &messages).unwrap().search(&Search { query, ..Search::default() });
    assert_eq!(page.terms, ["1️⃣", "café"]);
    assert_eq!(page.hits[0].terms, [0, 1]);
}

#[test]
fn ranked_search_matches_either_sigma_and_keeps_the_original_snippet() {
    for (query, word) in [("κόσμος", "ΚΌΣΜΟΣ"), ("ΚΌΣΜΟΣ", "κόσμος"), ("ΚΌΣΜΟΣ", "κο\u{301}σμος")]
    {
        let text = format!("{}{word}{}", "🙂".repeat(50), ".".repeat(100));
        let messages = [Message { text: 0..text.len(), ..Message::default() }];
        let page = Batch::new(&text, &messages).unwrap().search(&Search { query, ..Search::default() });
        assert_eq!(page.hits.len(), 1);
        assert_eq!(page.hits[0].snippet, format!("…{}{word}{}…", "🙂".repeat(40), ".".repeat(94)));
        assert_eq!(page.hits[0].terms, [0]);
        assert_eq!(page.terms, [telegram_message_search::lower(query)]);
    }
    let text = "ΚΌΣΜΟΣ\u{301}";
    let messages = [Message { text: 0..text.len(), ..Message::default() }];
    let page = Batch::new(text, &messages).unwrap().search(&Search { query: "κόσμος", ..Search::default() });
    assert!(page.hits.is_empty());
}

#[test]
fn ranked_search_matches_the_micro_sign_and_greek_mu_in_measurements() {
    let texts = ["10µm 10µm", "10μm 10μm", "10ΜM 10ΜM", "10mm 10mm"];
    let buffer = texts.concat();
    let mut start = 0;
    let messages = texts.map(|text| {
        let end = start + text.len();
        let message = Message { text: start..end, title: text, ..Message::default() };
        start = end;
        message
    });
    let batch = Batch::new(&buffer, &messages).unwrap();
    for query in ["10µm", "10μm", "10ΜM"] {
        let page = batch.search(&Search { query, ..Search::default() });
        assert_eq!(page.hits.len(), 3, "{query}");
        for (hit, text) in page.hits.iter().zip(texts) {
            assert_eq!(hit.snippet, text);
            assert_eq!(hit.score, page.hits[0].score);
        }
    }
    assert_eq!(snippets("📏 10µm", "10μm"), ["📏 10µm"]);
    assert!(snippets("10µm", "10mm").is_empty());
}

#[test]
fn ranking_counts_both_sigmas_in_words_phrases_and_titles() {
    let texts = ["ΝΈΟΣ ΚΌΣΜΟΣ κόσμος", "νέος κόσμος κόσμος", "νέος κόσμος άλλος"];
    let buffer = texts.concat();
    let mut start = 0;
    let messages = texts.map(|text| {
        let end = start + text.len();
        let title = if start == 0 { "ΝΈΟΣ ΚΌΣΜΟΣ" } else { "νέος κόσμος" };
        let message = Message { text: start..end, title, ..Message::default() };
        start = end;
        message
    });
    let batch = Batch::new(&buffer, &messages).unwrap();
    let stats = batch.analytics(0..=0, 3, 10);
    assert!(stats.top_words.contains(&("κόσμοσ".into(), 1)));
    assert!(stats.top_words.contains(&("κόσμος".into(), 4)));
    let page = batch.search(&Search { query: "νέος κόσμος", ..Search::default() });
    assert_eq!(page.hits.iter().map(|hit| hit.index).collect::<Vec<_>>(), [0, 1, 2]);
    assert_eq!(page.hits[0].score, page.hits[1].score);
    assert!(page.hits[1].score > page.hits[2].score);
    let repeated = batch.search(&Search { query: "κόσμος ΚΌΣΜΟΣ", ..Search::default() });
    assert_eq!(repeated.terms, ["κόσμος"]);
    assert_eq!(repeated.hits[0].score, repeated.hits[1].score);
}

#[test]
fn repeated_query_counts_whole_words_in_each_message() {
    let texts = ["cat🙂Cat", "cat—dog", "cats cat"];
    let buffer = texts.concat();
    let mut start = 0;
    let messages = texts.map(|text| {
        let end = start + text.len();
        let message = Message { text: start..end, ..Message::default() };
        start = end;
        message
    });
    let batch = Batch::new(&buffer, &messages).unwrap();
    let page = batch.search(&Search { query: "cat CAT", ..Search::default() });
    assert_eq!(page.terms, ["cat"]);
    assert_eq!(page.hits.len(), 3);
    assert_eq!(page.hits[0].index, 0);
    assert!(page.hits[0].score > page.hits[1].score);
    assert_eq!(page.hits[1].score, page.hits[2].score);
}

#[test]
fn ranked_search_finds_a_turkish_dotted_capital_i_with_a_plain_i() {
    for (query, word) in [("istanbul", "İstanbul"), ("istanbul", "İSTANBUL"), ("İstanbul", "istanbul"), ("izmir", "I\u{307}zmir")] {
        let text = format!("{}{word}{}", "🙂".repeat(50), ".".repeat(100));
        let messages = [Message { text: 0..text.len(), ..Message::default() }];
        let page = Batch::new(&text, &messages).unwrap().search(&Search { query, ..Search::default() });
        assert_eq!(page.hits.len(), 1, "{query} in {word}");
        assert!(page.hits[0].snippet.starts_with(&format!("…{}{word}", "🙂".repeat(40))), "{}", page.hits[0].snippet);
    }
}

#[test]
fn statistics_count_one_word_with_and_without_an_emoji_presentation_selector_before_it() {
    let cases: [(&str, usize, &[(&str, usize)]); 5] = [
        ("❤️ coffee ❤️coffee coffee", 3, &[("coffee", 3)]),
        ("♥\u{fe0e}coffee ❤️❤️coffee coffee♥\u{fe0e}coffee", 4, &[("coffee", 4)]),
        ("❤️ ☕️ \u{fe0f}", 0, &[]),
        ("❤️Кофе кофе", 2, &[("кофе", 2)]),
        ("coffee coffee 1️⃣", 3, &[("coffee", 2)]),
    ];
    for (text, total, top) in cases {
        let messages = [Message { text: 0..text.len(), ..Message::default() }];
        let stats = Batch::new(text, &messages).unwrap().analytics(0..=1, 10, 10);
        let expected: Vec<_> = top.iter().map(|&(word, n)| (word.to_owned(), n)).collect();
        assert_eq!((stats.total_words, stats.top_words), (total, expected), "{text}");
    }
}

#[test]
fn a_word_directly_after_a_symbol_keycap_is_the_plain_word() {
    for text in ["#️⃣coffee coffee", "*️⃣coffee coffee", "#\u{20e3}coffee coffee", "#️⃣ coffee #️⃣ coffee"] {
        let messages = [Message { text: 0..text.len(), ..Message::default() }];
        let batch = Batch::new(text, &messages).unwrap();
        let page = batch.search(&Search { query: text, ..Search::default() });
        assert_eq!((page.hits.len(), page.terms), (1, vec!["coffee".to_owned()]), "{text}");
        let stats = batch.analytics(0..=1, 10, 10);
        assert_eq!((stats.total_words, stats.top_words), (2, vec![("coffee".to_owned(), 2)]), "{text}");
    }
    let text = "1️⃣coffee";
    let messages = [Message { text: 0..text.len(), ..Message::default() }];
    let page = Batch::new(text, &messages).unwrap().search(&Search { query: text, ..Search::default() });
    assert_eq!((page.hits.len(), page.terms), (1, vec![text.to_owned()]));
}

#[test]
fn a_word_after_a_variation_selector_or_enclosing_mark_is_the_plain_word() {
    for text in [
        "∪\u{fe00}coffee coffee",
        "✌\u{fe0d}coffee coffee",
        "🛑\u{20e0}coffee coffee",
        "☐\u{20dd}coffee coffee",
        "▢\u{20e2}coffee coffee",
        "♥\u{20e4}coffee coffee",
    ] {
        let messages = [Message { text: 0..text.len(), ..Message::default() }];
        let batch = Batch::new(text, &messages).unwrap();
        let page = batch.search(&Search { query: text, ..Search::default() });
        assert_eq!((page.hits.len(), page.terms), (1, vec!["coffee".to_owned()]), "{text:?}");
        let stats = batch.analytics(0..=1, 10, 10);
        assert_eq!((stats.total_words, stats.top_words), (2, vec![("coffee".to_owned(), 2)]), "{text:?}");
    }
}

fn top_words(text: &str) -> (usize, Vec<(String, usize)>) {
    let messages = [Message { text: 0..text.len(), ..Message::default() }];
    let stats = Batch::new(text, &messages).unwrap().analytics(0..=1, 10, 10);
    (stats.total_words, stats.top_words)
}

fn snippets(text: &str, query: &str) -> Vec<String> {
    let messages = [Message { text: 0..text.len(), ..Message::default() }];
    let page = Batch::new(text, &messages).unwrap().search(&Search { query, ..Search::default() });
    page.hits.iter().map(|hit| hit.snippet.to_string()).collect()
}

#[test]
fn statistics_keep_a_hebrew_acronym_as_one_word() {
    for text in ["צה״ל צה״ל צה״ל", "״צה״ל״, צה״ל! (צה״ל)"] {
        assert_eq!(top_words(text), (3, vec![("צה״ל".to_owned(), 3)]), "{text}");
    }
    assert_eq!(top_words("דו״ח״כ"), (1, vec![("דו״ח״כ".to_owned(), 1)]));
    for (text, total) in [("abc״def", 2), ("צה״ def", 2), ("צה״״ל", 2), ("צה ״ ל", 2), ("״", 0)] {
        assert_eq!(top_words(text).0, total, "{text}");
    }
    assert_eq!(snippets("צה\"ל", "צה״ל"), ["צה\"ל"]);
}

#[test]
fn search_finds_a_conjunct_written_with_a_zero_width_joiner() {
    for word in ["क्\u{200d}ष", "ক্\u{200d}ষ", "ക്\u{200d}ഷ"] {
        assert!(words(word).eq([word]), "{word}");
        assert_eq!(snippets(word, word), [word]);
        let longer = format!("अ {word}ा।");
        assert_eq!(snippets(&longer, word), Vec::<String>::new(), "a vowel sign stays part of its letter");
        let sentence = format!("🙂 {word}।");
        assert_eq!(snippets(&sentence, word), [sentence.as_str()]);
        assert_eq!(snippets(word, &format!("{word}{word}")), Vec::<String>::new());
    }
    assert!(words("क्\u{200d} ष").eq(["क्", "ष"]));
    assert!(words("क\u{200d}ष").eq(["क", "ष"]));
    assert!(words("ශ්\u{200d}රී").eq(["ශ්", "රී"]));
    assert!(words("👨\u{200d}👩 a\u{200d}b").eq(["a", "b"]));
    assert_eq!(snippets("क्षेत्र", "क्षेत्र"), ["क्षेत्र"]);
}

#[test]
fn a_pasted_catalog_list_matches_each_reference_after_a_long_intro() {
    let query = (0..60).map(|id| format!("ref{id:03}")).collect::<Vec<_>>().join(" ");
    let intro = "🏷️ Stock available for delivery. ".repeat(105);
    let mut text = String::new();
    let messages: Vec<_> = (0..100)
        .map(|i| {
            let start = text.len();
            text.push_str(&format!("{i}: {intro}{query}"));
            assert!(text[start..].encode_utf16().count() <= 4096);
            Message { text: start..text.len(), ..Message::default() }
        })
        .collect();
    let batch = Batch::new(&text, &messages).unwrap();
    let page = batch.search(&Search { query: &query, ..Search::default() });
    assert_eq!(page.scanned, 100);
    assert_eq!(page.next_offset, Some(30));
    assert!(page.hits.iter().all(|hit| hit.terms.len() == 60 && hit.snippet.contains("ref000")));
}

#[test]
fn repeated_street_names_rank_the_same_on_the_first_page_in_either_spelling() {
    let mixed = "Straße ".repeat(40);
    let upper = "STRASSE ".repeat(40);
    let once = format!("STRASSE {}", "Berlin ".repeat(39));
    let text = format!("{mixed}{upper}{once}");
    let mut messages = vec![Message { text: mixed.len() + upper.len()..text.len(), ..Message::default() }; 100];
    messages[98].text = 0..mixed.len();
    messages[99].text = mixed.len()..mixed.len() + upper.len();
    let batch = Batch::new(&text, &messages).unwrap();
    for query in ["STRASSE", "Straße", "Straße STRASSE"] {
        let page = batch.search(&Search { query, count: 2, ..Search::default() });
        assert_eq!([page.hits[0].index, page.hits[1].index], [98, 99]);
        assert_eq!(page.hits[0].score, page.hits[1].score);
        assert_eq!(page.terms.len(), query.split_whitespace().count());
        assert_eq!(page.next_offset, Some(2));
    }
}

#[test]
fn a_later_exact_spelling_does_not_move_the_snippet_past_the_first_street() {
    for (first, last) in [("Straße", "STRASSE"), ("STRASSE", "Straße")] {
        let text = format!("Erste {first}: {} Letzte {last}", "weiter gehen. ".repeat(150));
        let result = snippets(&text, last);
        assert!(result[0].starts_with(&format!("Erste {first}: ")), "{}", result[0]);
        assert!(result[0].ends_with('…'));
    }
}

#[test]
fn search_reads_sharp_s_and_double_s_as_the_same_letters() {
    for (word, query) in [("Straße", "STRASSE"), ("Straße", "strasse"), ("STRASSE", "Straße"), ("STRAẞE", "strasse")] {
        let text = format!("{}{word}{}", "🙂".repeat(50), ".".repeat(100));
        let expected = format!("…{}{word}{}…", "🙂".repeat(40), ".".repeat(100 - word.chars().count()));
        assert_eq!(snippets(&text, query), [expected], "{query} in {word}");
    }
    let text = format!("{} Straße {}", "ß".repeat(100), "a".repeat(200));
    assert!(snippets(&text, "STRASSE")[0].contains("Straße"));
    for (word, query) in [("Maß", "mas"), ("Maß", "smus"), ("ß", "s"), ("Straße", "strase"), ("Strase", "straße")] {
        assert_eq!(snippets(word, query), Vec::<String>::new(), "{query} in {word}");
    }
    for (word, query) in [("Straße", "Stra"), ("Straße", "aße"), ("ssß", "ß"), ("sß", "ss"), ("ß\u{301} ß", "ss")] {
        assert_eq!(snippets(word, query), [word], "{query} in {word}");
    }
    assert_eq!(snippets("STRASSE", "Straßenbahn"), Vec::<String>::new());
    assert_eq!(snippets("Straßenbahn", "STRASSE"), ["Straßenbahn"]);
}
