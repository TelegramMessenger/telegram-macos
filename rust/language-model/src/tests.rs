use super::{
    ARABIC, CYRILLIC, DEVANAGARI, LANGUAGES, LATIN, Sample, Script, hypotheses_into,
    is_composed_starter, is_devanagari_inert_mark, prepare, sentences,
};
use std::collections::HashSet;
use std::mem::size_of_val;
use std::time::{Duration, Instant};
use telegram_characters::{combining_class, composed, follows_a_part};

#[test]
fn listed_words_and_scores_match_swift() {
    for line in include_str!("../tests/swift.tsv").lines() {
        let (input, answer) = line.split_once('\t').unwrap();
        let mut fields = input.split(' ');
        let group = fields.next().unwrap().parse::<usize>().unwrap();
        let model = [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI][group];
        let words: Vec<_> = fields.collect();
        let (listed, expected) = answer.split_once(' ').unwrap();
        let flags: String = words.iter().map(|word| if model.lists(word) { '1' } else { '0' }).collect();
        assert_eq!(flags, listed, "{input}");
        let scores = model.probabilities(&words);
        assert_eq!(scores.len(), model.languages.len());
        let mut results = expected.split(' ');
        for (code, score) in model.languages.iter().zip(scores) {
            let (language, bits) = results.next().unwrap().split_once('=').unwrap();
            assert_eq!(*code, language);
            let value = f64::from_bits(u64::from_str_radix(bits, 16).unwrap());
            assert!((value - score).abs() <= value * 1e-12, "{input} {code}: {score} vs {value}");
        }
        assert!(results.next().is_none());
    }
}

#[test]
fn a_full_sample_keeps_one_score_per_language() {
    let word = "𐀀".repeat(512);
    for model in [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI] {
        assert!(!model.lists(&word));
        assert_eq!(model.probabilities(&[&word]), vec![0.0; model.languages.len()]);
        assert_eq!(model.probabilities(&["a"; 512]).len(), model.languages.len());
    }
}

#[test]
fn only_observed_pairs_need_their_own_rows() {
    let mut bytes = 0;
    for model in [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI] {
        let n = model.languages.len();
        assert_eq!(&model.pairs[..n], vec![0; n]);
        assert_eq!(model.pairs.len(), (1 + model.rows.iter().filter(|&&row| row != 0).count()) * n);
        bytes += size_of_val(model.keys)
            + size_of_val(model.offsets)
            + size_of_val(model.listings)
            + size_of_val(model.numbers)
            + size_of_val(model.rows)
            + size_of_val(model.pairs)
            + size_of_val(model.openings)
            + size_of_val(model.letters);
    }
    assert!(bytes < 560 * 1024, "{bytes}");
}

#[test]
fn every_spelling_is_in_its_bucket() {
    for model in [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI] {
        assert_eq!(model.offsets.first(), Some(&0));
        assert_eq!(usize::from(model.offsets[super::index::BUCKETS]), model.listings.len());
        for (bucket, range) in model.offsets.windows(2).enumerate() {
            for &(start, len, _, _) in &model.listings[usize::from(range[0])..usize::from(range[1])] {
                let key = &model.keys[start as usize..][..len as usize];
                assert_eq!(super::index::bucket(key), bucket, "{key}");
            }
        }
    }
}

#[test]
fn sentences_words_and_groups_match_swift() {
    fn label(script: Script) -> String {
        match script {
            Script::Single(code) => code.to_owned(),
            _ => format!("{script:?}").to_ascii_lowercase(),
        }
    }

    assert!(sentences(" \r\n\t").is_empty());
    assert!(prepare(Sample::Simple("")).words.is_empty());
    for row in include_str!("../tests/prepare.tsv").lines() {
        let fields: Vec<_> = row.split('\t').collect();
        let [text, simple, input, cuts, words, groups] = fields[..] else { panic!("{row}") };
        let parts = sentences(text);
        let lengths = parts.iter().map(|r| r.len().to_string()).collect::<Vec<_>>();
        assert_eq!(lengths.join(","), cuts, "{text}");
        if !parts.is_empty() {
            assert_eq!(parts.into_iter().map(|r| &text[r]).collect::<String>(), text);
        }
        let sample = if simple == "1" { Sample::Simple(input) } else { Sample::NormalizedLowercase(input) };
        let result = prepare(sample);
        let actual = result
            .words
            .iter()
            .map(|w| format!("{}:{}:{}", label(w.script), w.length, &result.text[w.range.clone()]))
            .collect::<Vec<_>>();
        assert_eq!(actual.join(","), words, "{text}");
        let mut grouped = result
            .groups()
            .into_iter()
            .map(|(script, weight, list)| format!("{}:{weight}:{}", label(script), list.join(",")))
            .collect::<Vec<_>>();
        grouped.sort();
        assert_eq!(grouped.join(";"), groups, "{text}");
    }
}

#[test]
fn fullwidth_periods_end_sentences_without_changing_their_original_text() {
    for (text, expected) in [
        ("Hello． Привет!", vec!["Hello． ", "Привет!"]),
        ("今日は晴れ． It is warm.", vec!["今日は晴れ． ", "It is warm."]),
        ("A． one． Two．", vec!["A． one． ", "Two．"]),
        ("The price is 3．14． Next item.", vec!["The price is 3．14． ", "Next item."]),
        ("example．com is ready． Next item.", vec!["example．com is ready． ", "Next item."]),
    ] {
        let parts = sentences(text).into_iter().map(|range| &text[range]).collect::<Vec<_>>();
        assert_eq!(parts, expected, "{text}");
        assert_eq!(parts.concat(), text);
    }
}

#[test]
fn fullwidth_periods_keep_the_same_unspaced_and_lowercase_exceptions() {
    for text in ["A． Smith arrived． tomorrow", "3．14", "example．com", "hello．Next", "A． B． Jay!"] {
        assert_eq!(sentences(text), [0..text.len()], "{text}");
    }
}

fn hides_a_language(text: &str, target: &str) -> bool {
    let sure = |text: &str| {
        let mut out = [(0, 0.0); 2];
        let count = hypotheses_into(Sample::Simple(&text.to_lowercase()), &mut out);
        out[..count].iter().filter(|(index, _)| LANGUAGES[*index] != target).map(|(_, value)| value).sum::<f64>() >= 0.9
    };
    !sure(text) && !sentences(text).into_iter().any(|range| sure(&text[range]))
}

fn check_sentences(rows: &[&[&str]]) {
    for &expected in rows {
        let text = expected.concat();
        let parts = sentences(&text).into_iter().map(|range| &text[range]).collect::<Vec<_>>();
        assert_eq!(parts, expected, "{text}");
    }
}

#[test]
fn lowercase_after_a_script_change_does_not_hide_the_other_language() {
    assert!(!hides_a_language("See you tomorrow at the station. давайте встретимся там утром", "ru"));
    check_sentences(&[
        &["See you tomorrow at the station. ", "давайте встретимся там утром"],
        &["Встретимся завтра… ", "see you tomorrow"],
        &["See you tomorrow. then we can talk"],
        &["A. и друзья"],
        &["example.com"],
    ]);
}

#[test]
fn halfwidth_ideographic_stops_end_japanese_sentences() {
    assert!(!hides_a_language("明日は駅で会いましょう｡ Давайте встретимся там утром.", "ru"));
    check_sentences(&[
        &["明日は駅で会いましょう｡ ", "Давайте встретимся там утром."],
        &["今日は晴れです｡", "This is a new sentence."],
        &["｢ﾊｲ｡｣", "ｵﾔｽﾐ｡"],
        &["ｶﾀｶﾅ｡", "ﾋﾗｶﾞﾅ｡"],
        &["Hi!да｡host"],
        &["example｡com"],
    ]);
}

#[test]
fn sentence_stops_of_more_scripts_end_sentences() {
    check_sentences(&[
        &["ᑕᐃᓐᓇᖅᑐᖅ᙮ ", "This is the next sentence."],
        &["ᠰᠠᠢᠨ ᠪᠠᠢᠨ᠎ᠠ ᠤᠤ᠃ ", "This is the next sentence."],
        &["ܫܠܡܐ ܥܠܝܟܘܢ܀ ", "This is the next sentence."],
        &["ߊߟߎ߹ ", "This is the next sentence."],
        &["ᱡᱚᠢᠢ᱾ ", "Давайте встретимся там утром."],
        &["ꦱꦸꦒꦼꦁ꧉ ", "This is the next sentence."],
        &["ᬓᬫᬶ᭞ ", "This is the next sentence."],
        &["ꯅꯥꯡꯉꯤ꯫ ", "Давайте встретимся там утром."],
        &["Really‽ ", "This is the next sentence."],
        &["你好﹗", "This is the next sentence."],
        &["𑅁 ", "This is the next sentence."],
    ]);
}

#[test]
fn emoji_outside_the_symbol_blocks_stay_with_the_sentence_before_them() {
    check_sentences(&[
        &["Добрый день.⭐ ", "Hello again."],
        &["Сейчас 8 утра.⏰ ", "Hello again."],
        &["Уже поздно.⌚ ", "Hello again."],
        &["Готово!⭕ ", "Hello again."],
        &["Всё ок.⬛⬜ ", "Hello again."],
        &["Хорошо.🆗 ", "Hello again."],
        &["Играем.🀄 ", "Hello again."],
        &["Скоро.⏳ ", "Hello again."],
    ]);
}

#[test]
fn more_closing_quotes_and_brackets_stay_with_their_sentence() {
    check_sentences(&[
        &["他說〝明天見。〞 ", "This is the next sentence."],
        &["他說〝明天見！〟", "This is the next sentence."],
        &["〖明天見。〗", "This is the next sentence."],
        &["〚明天見。〛 ", "This is the next sentence."],
        &["﹙明天見。﹚ ", "This is the next sentence."],
        &["｟明天見。｠ ", "This is the next sentence."],
        &["﴿الحمد لله رب العالمين۔﴾ ", "This is the next sentence."],
        &["⟨yes.⟩ ", "This is the next sentence."],
        &["བཀྲ་ཤིས་བདེ་ལེགས།༽ ", "This is the next sentence."],
    ]);
}

#[test]
fn closing_quotes_and_brackets_stay_with_their_sentence() {
    assert!(!hides_a_language("„Wir treffen uns morgen am Bahnhof.“ Давайте встретимся там утром.", "ru"));
    check_sentences(&[
        &["„Wir treffen uns morgen.“ ", "Давайте встретимся."],
        &["»Wir treffen uns morgen.« ", "Давайте встретимся."],
        &["‚Wir kommen!‘ ", "Давайте встретимся."],
        &["‹Nous arrivons demain.› ", "Давайте встретимся."],
        &["›Wir kommen?‹ ", "Давайте встретимся."],
        &["他说：《我们明天见。》", "Давайте встретимся."],
        &["【明天见！】", "〈明天见？〉", "〔明天见。〕", "〖明天见。〗", "［明天见。］", "再见"],
        &["He left. ", "“Давайте встретимся.” ", "«Bonjour.» ", "„Hallo.“"],
    ]);
}

#[test]
fn double_exclamation_and_question_marks_end_a_sentence() {
    assert!(!hides_a_language("See you tomorrow at the station‼️ Давайте встретимся там утром", "ru"));
    check_sentences(&[
        &["See you tomorrow‼ ", "Давайте встретимся."],
        &["See you tomorrow‼️ ", "Давайте встретимся⁉️ ", "Yes"],
        &["See you tomorrow⁇ ", "Давайте встретимся⁈ ", "Yes⁉"],
        &["See you tomorrow‼️", "Давайте встретимся."],
        &["example.com‼️да"],
        &["go!\u{fe0f}界"],
    ]);
}

#[test]
fn an_emoji_after_the_mark_does_not_join_two_sentences() {
    assert!(!hides_a_language("See you tomorrow at the station!😀 Давайте встретимся там утром", "ru"));
    check_sentences(&[
        &["See you tomorrow!😀 ", "Давайте встретимся."],
        &["See you tomorrow.👍🏽❤️ ", "Давайте встретимся?🇺🇦 ", "Yes!👨‍👩‍👧"],
        &["(See you!)😀\n", "Да"],
        &["go?🙂界"],
        &["See you.😀 tomorrow"],
        &["你好。", "😀 Да"],
    ]);
}

#[test]
fn a_closing_quote_after_an_emoji_keeps_the_sentence_boundary() {
    assert!(!hides_a_language("“See you tomorrow at the station!😀” Давайте встретимся там утром", "ru"));
    check_sentences(&[
        &["“See you tomorrow!😀” ", "Давайте встретимся."],
        &["(«Coming?👍🏽❤️») ", "Yes!"],
        &["“Go?🙂”界"],
        &["“See you.😀” tomorrow"],
    ]);
}

#[test]
fn fast_tables_agree_with_unicode() {
    let fixture: std::collections::HashMap<_, _> = include_str!("../tests/classification.txt")
        .lines()
        .map(|line| line.split_once(' ').unwrap())
        .collect();
    let ranges = |name: &str| {
        let edges: Vec<_> = fixture[name].split_whitespace().map(|n| u32::from_str_radix(n, 16).unwrap()).collect();
        move |code| edges.partition_point(|&edge| edge <= code) % 2 == 1
    };
    let (letter, digit, simple) = (ranges("letter"), ranges("digit"), ranges("simple"));
    let mut lower = String::new();
    for code in 0..=0x10FFFFu32 {
        let Some(c) = char::from_u32(code) else { continue };
        let expected = (letter(code).then(|| Script::of(c).unwrap()), digit(code));
        if simple(code) && super::words::lower(c) != c {
            lower.extend([c, super::words::lower(c)]);
        }
        assert_eq!(super::words::classify(c), expected, "U+{code:04X}");
        if is_composed_starter(c) {
            let s = c.to_string();
            assert_eq!(combining_class(c), 0, "U+{code:04X}");
            assert!(!follows_a_part(c), "U+{code:04X}");
            assert_eq!(composed(&s), s, "U+{code:04X}");
        }
        if is_devanagari_inert_mark(c) {
            let cc = combining_class(c);
            assert!(cc == 0 || c == '\u{94d}', "U+{code:04X}");
            let s = c.to_string();
            assert_eq!(composed(&s), s, "U+{code:04X}");
            for base in (0x0900..=0x097Fu32).filter_map(char::from_u32) {
                if is_composed_starter(base) || is_devanagari_inert_mark(base) {
                    let pair = format!("{base}{c}");
                    assert_eq!(composed(&pair), pair, "U+{:04X}+U+{code:04X}", base as u32);
                }
            }
        }
    }
    assert_eq!(lower, fixture["lower"]);
}

#[test]
fn long_text_without_spaces_is_read_in_one_pass() {
    let start = Instant::now();
    for part in ["a", "-", "a.", "A1."] {
        let text = format!("{} end", part.repeat(16_000 / part.len()));
        assert!(prepare(Sample::Simple(&text)).words.len() <= 8_001, "{part}");
    }
    assert!(start.elapsed() < Duration::from_secs(4));
}

#[test]
fn a_link_fragment_is_not_a_foreign_sentence() {
    for link in [
        "example.org#see-you-tomorrow-at-the-station",
        "example.org:8080/see-you-tomorrow-at-the-station",
        "https://example.org#see-you-tomorrow-at-the-station",
    ] {
        assert!(hides_a_language(link, "ru"), "{link}");
        assert!(prepare(Sample::Simple(link)).words.is_empty());
    }
}

#[test]
fn only_whole_addresses_are_left_out() {
    for (text, expected) in [
        ("one http://two three", "one three"),
        ("one 1http://two three", "one three"),
        ("one HTTPS://Two?q=three four", "one four"),
        ("one ://two three", "one two three"),
        ("one www.two three", "one three"),
        ("one two@three four", "one four"),
        ("one two@ three @four", "one two three"),
        ("one #two three", "one three"),
        ("one #twoé three", "one twoé three"),
        ("one#two three", "one two three"),
        ("one /two three", "one three"),
        ("one/two three", "one two three"),
        ("one $two three", "one three"),
        ("one two.three four", "one four"),
        ("one two.three/four five", "one five"),
        ("one two.t three", "one two t three"),
        ("one two.three-four five", "one four five"),
        ("one two..three four", "one two three four"),
        ("one two.three.f four", "one f four"),
        ("one -two.three, four", "one four"),
        ("один.two three", "один two three"),
        ("one.два три", "one два три"),
        ("one two.threeé four", "one two threeé four"),
        ("one two+three.four five", "one two five"),
        ("one two.three_four five", "one two three four five"),
        ("one two.three?four five", "one five"),
        ("one two.three#four five", "one five"),
        ("one two.three:8080/four five", "one five"),
        ("one two.three:four five", "one four five"),
    ] {
        let prepared = prepare(Sample::Simple(text));
        let joined = prepared.words.iter().map(|w| &prepared.text[w.range.clone()]).collect::<Vec<_>>().join(" ");
        assert_eq!(joined, expected, "{text}");
    }
}

#[test]
fn word_lists_are_clean_and_have_no_repeats() {
    for line in include_str!("../words.txt").lines() {
        let mut fields = line.splitn(3, '\t');
        let script = match fields.next().unwrap() {
            "latin" => Script::Latin,
            "cyrillic" => Script::Cyrillic,
            "arabic" => Script::Arabic,
            "devanagari" => Script::Devanagari,
            other => panic!("{other}"),
        };
        let language = fields.next().unwrap();
        let words: Vec<_> = fields.next().unwrap().split(' ').collect();
        assert!(words.len() > 200, "{language}");
        assert_eq!(words.iter().copied().collect::<HashSet<_>>().len(), words.len(), "{language}");
        for word in words {
            let read = prepare(Sample::Simple(word));
            let actual: Vec<_> = read.words.iter().map(|w| &read.text[w.range.clone()]).collect();
            assert_eq!(actual, vec![word], "{language} {word}");
            assert_eq!(read.words.first().map(|w| w.script), Some(script), "{language} {word}");
        }
    }
}

#[test]
fn hypotheses_match_recorded_values_and_mixed_scripts() {
    for (text, expected) in [
        ("Internet problem", [("nb", 0.27798822749330426), ("de", 0.2586799582515694)].as_slice()),
        ("Merci", &[("fr", 0.768898229374038), ("it", 0.010721053716517324)]),
        ("до завтра", &[("uk", 0.6147204837992114), ("ru", 0.3534896295892953)]),
        ("dobar dan", &[("hr", 0.850690475961954), ("id", 0.05095181458431129)]),
        ("नमस्ते दोस्त", &[("hi", 0.9956788935913103)]),
        ("سلام دوست", &[("fa", 0.5101551599805119), ("ur", 0.4867131135311733)]),
        ("你好", &[("zh-Hans", 0.640495867768595), ("zh-Hant", 0.340909090909091)]),
        ("Muzes prijit zitra?", &[("cs", 0.9999444421636648)]),
        (
            "The meeting is moved to Thursday. Встречу перенесли на четверг.",
            &[("ru", 0.7125673500116281), ("en", 0.26468826138517904)],
        ),
    ] {
        let mut out = [(0usize, 0.0f64); 2];
        let count = hypotheses_into(Sample::Simple(text), &mut out);
        assert_eq!(count, expected.len(), "{text}");
        for ((index, value), &(code, expected_value)) in out[..count].iter().zip(expected) {
            assert_eq!(LANGUAGES[*index], code, "{text}");
            assert!((value - expected_value).abs() <= 1e-9, "{text} {code}: {value} vs {expected_value}");
        }
    }
    let mut empty = [(0usize, 0.0f64); 4];
    assert_eq!(hypotheses_into(Sample::Simple("!!!"), &mut empty), 0);
    assert_eq!(hypotheses_into(Sample::Simple("Internet problem"), &mut []), 0);
    let mut han = [(0usize, 0.0f64); 1];
    assert_eq!(hypotheses_into(Sample::Simple("駅前広場"), &mut han), 1);
    assert_eq!(LANGUAGES[han[0].0], "ja");
    assert!(han[0].1 >= 0.9);
}

#[test]
fn every_closing_bracket_and_rare_full_stop_keeps_the_sentence_boundary() {
    assert!(!hides_a_language("他说（明天见。︶ Давайте встретимся там утром.", "ru"));
    check_sentences(&[
        &["He said (floor \u{230a}x\u{2309}.) ", "Давайте встретимся."],
        &["Vertical ︵text。︶ ", "Давайте встретимся."],
        &["Tibetan ༺text།༻ ", "Давайте встретимся."],
        &["Ogham ᚛text.᚜ ", "Давайте встретимся."],
        &["Quine ⸢text.⸣ ", "Давайте встретимся."],
        &["Angle 〈text.\u{232a} ", "Давайте встретимся."],
        &["Tiny dot﹒ ", "Давайте встретимся."],
        &["እንደምን አደርክ፨ ", "Давайте встретимся."],
        &["Steno⸼ ", "Давайте встретимся."],
        &["ꛘꛚ꛳ ", "Давайте встретимся."],
        &["ꡀꡁ꡶ ", "Давайте встретимся."],
        &["ꣂꣃ꣎ ", "Давайте встретимся."],
        &["ꤊꤋ꤯ ", "Давайте встретимся."],
        &["ꫛꫜ꫰ ", "Давайте встретимся."],
    ]);
}
