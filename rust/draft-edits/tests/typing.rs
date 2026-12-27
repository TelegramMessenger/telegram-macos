#![forbid(unsafe_code)]

use telegram_draft_edits::typing_in_code;
use telegram_draft_marks::{LIMIT, scan};

#[test]
fn same_typing_decisions_as_swift() {
    for line in include_str!("typing.txt").lines() {
        let (fields, units) = line.split_once('|').unwrap();
        let (marker, answer) = fields.split_once(' ').unwrap();
        let marker = (marker != "-1").then(|| marker.parse().unwrap());
        let units: Vec<u16> = units.split_whitespace().map(|s| s.parse().unwrap()).collect();
        assert_eq!(typing_in_code(&units, marker), Some(answer == "1"), "{line}");
    }
}

#[test]
fn typing_checks_the_whole_draft_but_sending_keeps_its_limit() {
    let mut text = vec![32; LIMIT];
    text.extend("`x` `code --".encode_utf16());
    assert!(scan(&text).next().is_none());
    assert_eq!(typing_in_code(&text, None), Some(true));
    assert_eq!(typing_in_code(&text, Some(text.len())), None);
    assert_eq!(typing_in_code(&text, Some(usize::MAX)), None);
}
