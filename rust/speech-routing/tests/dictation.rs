#[path = "support/cases.rs"]
mod cases;

use cases::{number, text};
use telegram_speech_routing::{Schedule, Standing, enhanceable, insertion, joined, moved_selection};

fn scores(is_first: &str, heard: &str) -> String {
    let mut standing = Standing::default();
    let mut previous = String::new();
    let scores = heard.split(';').map(|heard| {
        let (current, confidence) = heard.split_once('=').expect("a text and its confidence");
        let current = text(current);
        standing.hear(&previous, &current, number(confidence));
        previous = current;
        format!("{:x}", standing.score(is_first == "1").to_bits())
    });
    scores.collect::<Vec<_>>().join(";")
}

/// Hears `h` samples of a loudness, asks `w` what is wanted now and tells `i` how much speech was inspected.
fn wanted(steps: &str) -> String {
    let mut schedule = Schedule::default();
    let mut heard = 0;
    let mut answers = Vec::new();
    for step in steps.split(' ') {
        match step.split_at(1) {
            ("h", sound) => {
                let (count, loudness) = sound.split_once('x').expect("how long and how loud");
                let (count, loudness) = (count.parse::<usize>().unwrap(), loudness.parse::<f32>().unwrap());
                schedule.hear((0..count).map(|place| if place % 2 == 0 { loudness } else { -loudness }));
                heard += count as u64;
            }
            ("w", _) => answers.push(schedule.wanted(heard).map_or("~".into(), |wanted| wanted.to_string())),
            (_, speech) => schedule.inspected(speech.parse().unwrap(), heard),
        }
    }
    answers.join(" ")
}

pub fn answer(case: &[&str]) -> String {
    match *case {
        ["insert", before, transcript, consumed, after] => {
            insertion(&text(before), &text(transcript), &text(consumed), &text(after))
        }
        ["join", head, tail] => joined(&text(head), &text(tail)),
        ["enhance", segment] => enhanceable(&text(segment)).unwrap_or("~").to_owned(),
        ["score", is_first, heard] => scores(is_first, heard),
        ["schedule", steps] => wanted(steps),
        _ => panic!("an unknown case: {case:?}"),
    }
}

#[test]
fn dictation_is_what_it_was_in_swift() {
    cases::repeat(include_str!("dictation.txt"), answer);
}

#[test]
fn the_selection_follows_the_replaced_text() {
    for (selection, expected) in
        [(14..14, 16..16), (14..20, 16..22), (20..22, 22..24), (1..3, 1..3), (1..4, 1..4), (6..8, 16..16)]
    {
        assert_eq!(moved_selection(selection, 4..14, 12), expected);
    }
}

#[test]
fn a_text_of_4096_signs_is_enhanced_and_a_longer_one_is_not() {
    let text = |letters: usize| format!("🙂 {}", "b".repeat(letters));
    assert_eq!(enhanceable(&text(4_093)), Some(&*text(4_093)));
    assert_eq!(enhanceable(&text(4_094)), None);
}

fn heard(texts: &[&str]) -> Standing {
    let mut standing = Standing::default();
    texts.windows(2).for_each(|pair| standing.hear(pair[0], pair[1], None));
    standing
}

#[test]
fn a_recognizer_that_keeps_its_words_is_trusted_more() {
    let stable = heard(&["", "Hello", "Hello how", "Hello how are", "Hello how are you"]);
    let unstable = heard(&["Privet", "Pre vet cock", "Previous cake ago", "Pretty cat a go"]);
    assert_eq!(stable.score(false), 1.0);
    assert!(unstable.score(false) < 0.5);
    assert_eq!(Standing::default().score(false), 0.5);
}

#[test]
fn a_surer_recognizer_wins_and_the_first_wins_a_tie() {
    let standing = |kept, confidence| Standing { kept, samples: 1.0, confidence };
    assert!(standing(0.9, Some(0.9)).score(false) > standing(0.9, Some(0.3)).score(true));
    assert!(standing(0.8, None).score(true) > standing(0.8, None).score(false));
}
