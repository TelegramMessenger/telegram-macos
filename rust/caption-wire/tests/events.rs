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
