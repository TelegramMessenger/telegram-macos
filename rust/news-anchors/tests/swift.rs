mod common;

use telegram_news_anchors::{Frame, ModeAnchor, ModeSwitch, Rows};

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
fn tops_left_over_from_removed_rows_do_not_panic() {
    let before = Rows::new(vec![1], vec![10.0], vec![0.0, 10.0, 20.0], 30.0).unwrap();
    let after = Rows::new(vec![1, 2, 3], vec![10.0; 3], vec![0.0, 10.0, 20.0], 30.0).unwrap();
    let anchor = ModeAnchor { id: 3, screen_top: Some(0.0), line: 0.0, fraction: 0.0 };
    let frame = Frame { height: 100.0, top_inset: 0.0, bottom_inset: 0.0 };
    let switch = ModeSwitch::new(&before, 0.0);
    let landing = switch.landing(&after, &[Some(1), Some(2), Some(3)], Some(anchor), &frame);
    assert_eq!(landing.build, landing.top..landing.top + frame.height);
}
