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

#[test]
fn mode_changes_use_the_last_occurrence_even_when_it_is_not_placed() {
    let rows = Rows::new(vec![7, 3, 7, 3], vec![20.0, 5.0, 40.0, 30.0], vec![0.0, 20.0, 25.0], 95.0).unwrap();
    for first in [7, 3, 0] {
        let copy = rows.clone();
        let find = |id| ModeAnchor::of(&copy, id, 40.0, 0.0, true, 5.0);
        let initial = find(first);
        for id in [0, 7, 3, 7] {
            let result = find(id);
            if id == 7 {
                let anchor = result.unwrap();
                assert_eq!(anchor.screen_top, Some(20.0));
                assert_eq!(anchor.fraction, 0.5);
            } else {
                assert!(result.is_none());
            }
        }
        assert_eq!(find(first), initial);
    }
}

#[test]
fn an_explicit_landing_clears_the_parked_anchor() {
    use telegram_news_anchors::{Parked, Scroll};

    let rows = Rows::new(vec![8, 9], vec![50.0; 2], vec![0.0, 50.0], 100.0).unwrap();
    let mut parked = Parked::default();
    for scroll in [Scroll::Top, Scroll::Bottom(9)] {
        parked.add(scroll, &rows, 55.0, 0.0);
        parked.add(Scroll::Keep, &rows, 55.0, 0.0);
        assert_eq!(parked.take(), (2, scroll, None));
        parked.add(Scroll::Keep, &rows, 55.0, 0.0);
        parked.add(scroll, &rows, 55.0, 0.0);
        assert_eq!(parked.take(), (2, scroll, None));
    }
    parked.add(Scroll::Keep, &rows, 55.0, 0.0);
    assert_eq!(parked.take(), (1, Scroll::Keep, Some((9, -5.0))));
}
