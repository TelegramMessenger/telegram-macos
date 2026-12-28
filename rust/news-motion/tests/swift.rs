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

#[test]
fn prefetch_keeps_ties_across_the_visible_rows_in_feed_order() {
    let v = Viewport::new(0.0, 20.0, 1.0).unwrap();
    let rows: Vec<_> = (0..40)
        .map(|key| {
            let top = key as f64 - 10.0;
            Row { key, top, bottom: top + 1.0 }
        })
        .collect();
    let expected: Vec<_> =
        (10..30).chain([9, 30, 31, 32, 33, 8, 34, 35, 36, 37, 7, 38, 39, 6, 5, 4, 3, 2, 1, 0]).collect();
    assert_eq!(v.prefetch_order(&rows, |_| true), expected);
}

#[test]
fn prefetch_checks_each_candidate_once_even_with_overlaps_and_repeated_heights() {
    let v = Viewport::new(0.0, 10.0, -1.0).unwrap();
    let rows: Vec<_> = (-20..30)
        .map(|key| {
            let top = key as f64;
            Row { key, top, bottom: top + if key % 3 == 0 { 0.0 } else { 2.0 } }
        })
        .collect();
    let calls = std::cell::RefCell::new(Vec::new());
    let keys = v.prefetch_order(&rows, |key| {
        calls.borrow_mut().push(key);
        key % 5 != 0
    });
    assert_eq!(calls.into_inner(), (-20..30).collect::<Vec<_>>());
    let mut expected: Vec<_> = rows.iter().filter(|row| row.key % 5 != 0).collect();
    expected.sort_by_key(|row| {
        if row.bottom <= 0.0 {
            -row.bottom as i64
        } else if row.top >= 10.0 {
            (row.key - 10) * 4
        } else {
            -1
        }
    });
    assert_eq!(keys, expected.iter().map(|row| row.key).collect::<Vec<_>>());
}

#[test]
fn filling_stubs_keeps_the_order_of_equal_distances() {
    let mut rows: Vec<_> = (0..100).map(|key| Row { key, top: key as f64, bottom: key as f64 + 1.0 }).collect();
    for velocity in [5.0, -5.0] {
        let view = Viewport::new(40.0, 20.0, velocity).unwrap();
        for shuffled in [false, true] {
            if shuffled {
                rows.swap(1, 84);
            }
            let mut keys: Vec<_> = rows.iter().map(|row| row.key).filter(|key| key % 7 != 2).collect();
            keys.sort_by_key(|&key| match key {
                ..=39 => (39 - key) * if velocity > 0.0 { 4 } else { 1 },
                60.. => (key - 60) * if velocity < 0.0 { 4 } else { 1 },
                _ => -1,
            });
            assert_eq!(view.fill_order(&[], &rows, |key| key % 7 == 2), keys);
        }
        rows.swap(1, 84);
    }
}
