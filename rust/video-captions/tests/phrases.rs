use video_captions::{CaptionWord, line_phrases};

fn words<'a>(text: &'a str, pauses: &[(usize, f64)]) -> (Vec<CaptionWord<'a>>, Vec<f64>) {
    let mut time = 0.0;
    text.split(' ')
        .enumerate()
        .map(|(index, text)| {
            time += pauses
                .iter()
                .find(|(at, _)| *at == index)
                .map_or(0.0, |(_, pause)| *pause);
            let start = time;
            time += 0.3;
            let word = CaptionWord {
                text,
                start,
                end: start + 0.3,
            };
            (word, text.chars().count() as f64 * 10.0)
        })
        .unzip()
}

fn lines(text: &str, max_width: f64, pauses: &[(usize, f64)]) -> Vec<String> {
    let (words, widths) = words(text, pauses);
    line_phrases(&words, &widths, 10.0, max_width)
        .into_iter()
        .map(|phrase| {
            let texts: Vec<_> = words[phrase.words].iter().map(|word| word.text).collect();
            texts.join(" ")
        })
        .collect()
}

#[test]
fn sentences_and_pauses_split() {
    assert_eq!(
        lines("one two three. four five six", 1000.0, &[]),
        ["one two three.", "four five six"]
    );
    assert_eq!(
        lines("one two three four five six", 1000.0, &[(3, 0.8)]),
        ["one two three", "four five six"]
    );
    assert_eq!(
        lines("one two three four five six", 1000.0, &[(3, 0.6)]),
        ["one two three four five six"]
    );
    assert_eq!(
        lines("say \"one two three.\" four five six", 1000.0, &[]),
        ["say \"one two three.\"", "four five six"]
    );
}

#[test]
fn a_sentence_ends_inside_closing_brackets() {
    for ending in [
        "「またね。」",
        "『またね！』",
        "（またね？）",
        "「『またね。』」",
    ] {
        let first = format!("彼は 言った {ending}");
        assert_eq!(
            lines(&format!("{first} 私は 手を 振った。"), 1000.0, &[]),
            [first.as_str(), "私は 手を 振った。"]
        );
    }
    let continuous = "彼は 私に 「またね」 と 言って 手を 振った。";
    assert_eq!(lines(continuous, 1000.0, &[]), [continuous]);
}

#[test]
fn a_short_phrase_joins_its_neighbour() {
    let text = "Yes. I think so too.";
    assert_eq!(lines(text, 1000.0, &[]), [text]);
    assert_eq!(
        lines(text, 1000.0, &[(1, 1.0)]),
        ["Yes.", "I think so too."]
    );
    assert_eq!(lines(text, 170.0, &[]), ["Yes.", "I think so too."]);
}

#[test]
fn a_wide_sentence_is_cut_into_balanced_lines() {
    let seven = ["abc"; 7].join(" ");
    assert_eq!(
        lines(&["abc"; 21].join(" "), 300.0, &[]),
        [seven.as_str(); 3]
    );
    let six = ["abc"; 6].join(" ");
    assert_eq!(lines(&["abc"; 12].join(" "), 300.0, &[]), [six.as_str(); 2]);
}

#[test]
fn a_clause_is_preferred() {
    assert_eq!(
        lines(
            "You just drag and drop your image to upload, and boom, remote code execution,",
            480.0,
            &[]
        ),
        [
            "You just drag and drop your image to upload,",
            "and boom, remote code execution,"
        ]
    );
}

#[test]
fn every_line_fits_and_no_word_is_lost() {
    let text: Vec<_> = (0..200)
        .map(|index| "w".repeat(1 + index * 7 % 11))
        .collect();
    let text = text.join(" ");
    let (words, widths) = words(&text, &[]);
    let phrases = line_phrases(&words, &widths, 10.0, 260.0);
    let order: Vec<_> = phrases
        .iter()
        .flat_map(|phrase| phrase.words.clone())
        .collect();
    assert_eq!(order, (0..200).collect::<Vec<_>>());
    for phrase in phrases {
        let spaces = 10.0 * (phrase.words.len() - 1) as f64;
        let width = widths[phrase.words.clone()].iter().sum::<f64>() + spaces;
        assert!(width <= 260.0, "{:?} is {width} wide", phrase.words);
    }
}

#[test]
fn a_word_wider_than_the_line_is_a_line_of_its_own() {
    let wide = "w".repeat(40);
    assert_eq!(
        lines(&format!("a {wide} b"), 200.0, &[]),
        ["a", wide.as_str(), "b"]
    );
}

#[test]
fn a_phrase_stays_a_little_and_never_overlaps_the_next() {
    let (words, widths) = words("one two three. four five six", &[(3, 0.1)]);
    let phrases = line_phrases(&words, &widths, 10.0, 1000.0);
    assert_eq!(phrases.len(), 2);
    assert_eq!(phrases[0].end, phrases[1].start);
    assert!((phrases[1].end - (words[5].end + 0.3)).abs() <= 1e-9);
}
