mod common;

use telegram_broadcast_timeline::{Entry, Listener, part_timestamp};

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
fn the_largest_numbers_do_not_overflow() {
    let mut listener = Listener::new(0, 0);
    listener.first_offset_ms = i64::MIN;
    for _ in 0..2 {
        let entry =
            Entry { timestamp_ms: i64::MAX, audio_duration_ms: Some(i64::MIN), has_video: false, ready_time: 0.0 };
        listener.append(entry);
    }
    listener.advance(0.0);
    listener.advance(f64::MAX);
    listener.buffered_ahead_ms(f64::INFINITY);
    listener.position_ms(f64::NAN);
    part_timestamp(i64::MIN);
}
