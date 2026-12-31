mod common;

use telegram_news_rail::{NotAscii, Reading, Relay};

#[test]
fn answers_recorded_from_the_swift_of_the_app() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once(" => ").expect("a case and its answer");
        assert_eq!(common::answer(case), expected, "{case}");
        count += 1;
    }
    assert!(count >= 200);
}

#[test]
fn other_alphabets_are_left_to_swift() {
    let reading = Reading { identity: "\u{e9}", fraction: 0.0, jumps: false, snaps: false };
    assert_eq!(Relay::default().take(&reading, 0.0), Err(NotAscii));
    assert_eq!(Relay::default().snaps(Some(&reading)), Err(NotAscii));
}
