#![forbid(unsafe_code)]

use telegram_event_streams::{Event, Filter, Kind};

#[test]
fn minimum_length_counts_characters_even_at_an_ascii_boundary() {
    let filter = Filter { min_length: 3, ..Filter::default() };
    let matches = |s: &str| {
        let mut event = Event::new(Kind::NewMessage);
        event.text = Some(s);
        filter.matches(&event, |text, query| text.contains(query))
    };
    assert!(matches("abc\u{301}"));
    assert!(matches("ab🌼"));
    assert!(!matches("ab"));
    assert!(!matches("a\r\n"));
    assert!(!matches("ab\u{301}"));
}
