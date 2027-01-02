use telegram_caption_wire::{
    Event, MAXIMUM_EVENT_BYTES, MAXIMUM_EVENTS, MAXIMUM_LANGUAGES_LENGTH, MAXIMUM_TEXT_BYTES, MAXIMUM_WORDS, Word,
    decode_events, encode_events,
};

fn word(text: &str) -> Word<'_> {
    Word { text: text.into(), start: -0.0, end: 1.0, join: true }
}

#[test]
fn the_word_budget_is_shared_across_commits_and_both_halves_of_a_partial() {
    let mut batch = vec![
        Event::Commit(vec![word("a"); MAXIMUM_WORDS - 2]),
        Event::Partial { open: vec![word("你")], tail: vec![word("👋")] },
    ];
    let bytes = encode_events(&batch).unwrap();
    assert_eq!(decode_events(&bytes).unwrap(), batch);
    batch.push(Event::Commit(vec![word("")]));
    assert_eq!(encode_events(&batch), None);
}

#[test]
fn the_byte_limit_includes_tags_and_counts() {
    let text = "a".repeat(4083);
    let mut words = vec![word(&text); 256];
    words[0] = word(&text[9..]);
    let bytes = encode_events(&[Event::Commit(words.clone())]).unwrap();
    assert_eq!(bytes.len(), MAXIMUM_EVENT_BYTES);
    assert_eq!(decode_events(&bytes), Some(vec![Event::Commit(words.clone())]));
    words[0] = word(&text[8..]);
    assert_eq!(encode_events(&[Event::Commit(words)]), None);
}

#[test]
fn event_and_utf8_limits_are_inclusive() {
    let mut events = vec![Event::Language("é".repeat(MAXIMUM_LANGUAGES_LENGTH / 2).into()); MAXIMUM_EVENTS];
    assert!(encode_events(&events).is_some());
    events.push(Event::Commit(vec![]));
    assert_eq!(encode_events(&events), None);
    assert_eq!(encode_events(&[Event::Language("é".repeat(MAXIMUM_LANGUAGES_LENGTH / 2 + 1).into())]), None);
    let text = "é".repeat(MAXIMUM_TEXT_BYTES / 2);
    assert!(encode_events(&[Event::Commit(vec![word(&text)])]).is_some());
    assert_eq!(encode_events(&[Event::Commit(vec![word(&(text + "a"))])]), None);
}

#[test]
fn nonfinite_times_and_probabilities_are_rejected_before_writing() {
    for value in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
        assert_eq!(encode_events(&[Event::Commit(vec![Word { start: value, ..word("a") }])]), None);
        assert_eq!(encode_events(&[Event::Commit(vec![Word { end: value, ..word("b") }])]), None);
        assert_eq!(encode_events(&[Event::EndOfTurn { at: value, probability: 0.0 }]), None);
        assert_eq!(encode_events(&[Event::EndOfTurn { at: 1.0, probability: value }]), None);
    }
}

#[test]
fn events_outside_the_limits_are_rejected() {
    fn words(count: usize, text: usize) -> Vec<Word<'static>> {
        vec![Word { text: "a".repeat(text).into(), start: 0.0, end: 0.0, join: false }; count]
    }
    let written = |events: &[Event]| encode_events(events).is_some();
    assert!(written(&[Event::Commit(words(MAXIMUM_WORDS, 0))]));
    assert!(!written(&[Event::Commit(words(1, 0)), Event::Partial { open: words(MAXIMUM_WORDS - 1, 0), tail: words(1, 0) }]));
    let exact_text = [Event::Commit(words(1, MAXIMUM_TEXT_BYTES))];
    assert_eq!(decode_events(&encode_events(&exact_text).unwrap()).as_deref(), Some(exact_text.as_slice()));
    let exact_languages = vec![Event::Language("en".into()); MAXIMUM_EVENTS];
    assert_eq!(decode_events(&encode_events(&exact_languages).unwrap()), Some(exact_languages));
    assert!(!written(&[Event::Commit(words(1, MAXIMUM_TEXT_BYTES + 1))]));
    assert!(!written(&[Event::Commit(words(300, 4000))]));
    assert!(!written(&vec![Event::Language("en".into()); MAXIMUM_EVENTS + 1]));
    for time in [f32::NAN, f32::INFINITY] {
        assert!(!written(&[Event::EndOfTurn { at: time, probability: 0.0 }]));
        assert!(!written(&[Event::Commit(vec![Word { text: "a".into(), start: 0.0, end: time, join: false }])]));
    }
}

#[test]
fn forged_events_are_rejected() {
    let commit = encode_events(&[Event::Commit(vec![Word { text: "Привіт".into(), start: 0.25, end: 0.5, join: true }])]).unwrap();
    for (index, byte) in [(commit.len() - 1, 2), (4, 9)] {
        let mut forged = commit.clone();
        forged[index] = byte;
        assert_eq!(decode_events(&forged), None, "{index}");
    }
    assert_eq!(decode_events(&[255, 255, 255, 255, 1]), None);
}

#[test]
fn events_keep_their_order_and_values() {
    let unit = Word { text: "Привіт".into(), start: 0.25, end: 0.5, join: true };
    let events = vec![
        Event::Language("uk".into()),
        Event::Partial {
            open: vec![unit.clone()],
            tail: vec![Word { text: "b".into(), start: 1.0, end: 2.0, join: false }],
        },
        Event::Commit(vec![unit, Word { text: "".into(), start: 0.0, end: 0.0, join: false }]),
        Event::EndOfTurn { at: 1.5, probability: 0.75 },
    ];
    let data = encode_events(&events).unwrap();
    assert_eq!(decode_events(&data), Some(events));
    for count in 0..data.len() {
        assert_eq!(decode_events(&data[..count]), None);
    }
    let mut extended = data;
    extended.push(0);
    assert_eq!(decode_events(&extended), None);
    assert_eq!(decode_events(&encode_events(&[]).unwrap()), Some(vec![]));
}
