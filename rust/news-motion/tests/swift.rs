mod common;

use telegram_news_motion::{InvalidViewport, ReadingMotion, Row, RowReach, ScrollSpeed, Step, Viewport};

#[test]
fn recorded_steps_and_orders() {
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
}

#[test]
fn an_eased_move_skips_follow_and_a_stalled_clock_stops_tracking() {
    let mut m = ReadingMotion::default();
    assert_eq!(m.move_to(50.0, 0.0, 20.0, 1.0, 0.0), Step::Run);
    assert_eq!(m.step(0.5, 0.0, false, true, || unreachable!()), (Some(40.0), true));
    assert_eq!(m.step(1.0, 0.0, false, true, || unreachable!()), (Some(50.0), false));
    assert_eq!(m.track(60.0, 50.0, 20.0, true, 1.0), Step::Run);
    assert_eq!(m.step(1.0, 50.0, false, true, || None), (Some(50.0), false));
}

#[test]
fn shifting_the_list_is_not_a_scroll() {
    let mut speed = ScrollSpeed::default();
    assert_eq!(speed.sampled_at(), None);
    speed.sample(10.0, 0.0);
    speed.shift(80.0);
    speed.sample(90.0, 0.01);
    assert_eq!(speed.sampled_at(), Some(0.01));
    assert_eq!(speed.velocity(0.01), 0.0);
}

#[test]
fn equal_distances_keep_the_order_given_by_swift() {
    let v = Viewport::new(0.0, 60.0, 1.0).unwrap();
    let row = |key| Row { key, top: 10.0, bottom: 20.0 };
    assert_eq!(v.fill_order(&[row(20), row(10)], &[row(2), row(4), row(10)], |key| key == 4), [20, 10, 2, 10]);
    assert!(v.prefetch_order(&[], |_| true).is_empty());
    assert_eq!(Viewport::new(0.0, -1.0, 1.0).err(), Some(InvalidViewport));
    assert_eq!(Viewport::new(f64::NAN, 1.0, 1.0).err(), Some(InvalidViewport));
    assert_eq!(Viewport::new(0.0, 1.0, f64::INFINITY).err(), Some(InvalidViewport));
}

#[test]
fn the_head_and_prepared_rows_survive_the_jump() {
    let mut r = RowReach::default();
    r.kept = Some(1000.0..1200.0);
    r.head_height = 30.0;
    r.prepare(50.0..100.0, 2.0);
    assert!(!r.evicts(20.0, 20.0, 20.0));
    assert!(!r.evicts(50.0, 20.0, 11.99));
    assert!(r.evicts(50.0, 20.0, 12.0));
    assert!(!r.evicts(980.0, 20.0, 12.0));
}
