mod common;

use telegram_news_rail::{NotAscii, Reading, Relay, Run, Runs, Viewport};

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
    let run = Run { first: 0, last: 0, top: 0.0 };
    assert_eq!(Runs::new(0, vec![run], &[Some("caf\u{e9}")], 1, 1.0).err(), Some(NotAscii));
    let table = Runs::new(0, vec![run], &[Some("a")], 1, 1.0).unwrap().unwrap();
    assert_eq!(table.placement("\u{212a}", 0.0), Err(NotAscii));
    assert_eq!(table.run("\u{212a}"), Err(NotAscii));
    let reading = Reading { identity: "\u{e9}", fraction: 0.0, jumps: false, snaps: false };
    assert_eq!(Relay::default().take(&reading, 0.0), Err(NotAscii));
    assert_eq!(Relay::default().snaps(Some(&reading)), Err(NotAscii));
}

#[test]
fn a_viewport_needs_height_to_show() {
    assert!(Viewport::new(0.0, 10.0, 5.0, 5.0, 100.0).is_none());
    assert!(Viewport::new(0.0, f64::NAN, 0.0, 0.0, 100.0).is_none());
}
