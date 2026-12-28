mod support;

use telegram_display_layout::{Layout, MOST_MONITORS, Monitor, Rect};

#[test]
fn whole_and_partial_windows_keep_the_largest_intersection() {
    use telegram_display_layout::{Layout, Monitor, Rect};
    let monitor = |left: i32, id, scale| Monitor {
        identifier: id,
        bounds: Rect { left, top: 0, right: left + 100, bottom: 100 },
        work_area: None, scale, refresh_rate: 60.0, is_primary: left == 0,
    };
    let layout = Layout::new(&[monitor(0, "A", 1.0), monitor(120, "B", 2.0)]).unwrap();
    let screen = |left, right| layout.screen_of(Rect { left, top: 0, right, bottom: 50 });
    assert_eq!(screen(0, 100), Some(0));
    assert_eq!(screen(100, 120), None);
    assert_eq!(screen(120, 200), Some(1));
    assert_eq!(screen(75, 145), Some(0));
    assert_eq!(screen(75, 146), Some(1));
}

#[test]
fn the_answers_of_swift_are_repeated_to_the_bit() {
    for (number, line) in include_str!("swift.txt").lines().enumerate() {
        let (case, expected) = line.split_once('\t').expect("a case and its answer");
        assert_eq!(support::answer(case).as_deref(), Some(expected), "case {number}");
    }
}

#[test]
fn a_list_it_does_not_answer_for_is_left_to_the_caller() {
    let bounds = Rect { left: 0, top: 0, right: 1920, bottom: 1080 };
    let monitor =
        Monitor { identifier: "a", bounds, work_area: None, scale: 1.0, refresh_rate: 60.0, is_primary: true };
    assert!(Layout::new(&[monitor]).is_some());
    assert!(Layout::new(&[Monitor { identifier: "экран", ..monitor }]).is_none());
    for scale in [0.0, 0.24, 16.5, f64::NAN, f64::INFINITY, -1.0] {
        assert!(Layout::new(&[Monitor { scale, ..monitor }]).is_none(), "{scale}");
    }
    assert!(Layout::new(&vec![monitor; MOST_MONITORS + 1]).is_none());
    let empty = Layout::new(&[]).expect("no monitors");
    assert!(empty.screens().is_empty() && empty.frame_of(bounds).is_none() && empty.location(1, 2).is_none());
    let far = Rect { left: i32::MIN, top: i32::MIN, right: i32::MAX, bottom: i32::MAX };
    let layout = Layout::new(&[Monitor { bounds: far, ..monitor }]).expect("the largest monitor");
    assert!(layout.frame_of(far).is_some() && layout.location(i32::MIN, i32::MAX).is_some());
}

#[test]
fn pointer_position_matches_the_frame_of_the_nearest_pixel() {
    use telegram_display_layout::{Layout, Monitor, Rect};
    let monitor = |left: i32, id, scale| Monitor {
        identifier: id,
        bounds: Rect { left, top: 0, right: left + 100, bottom: 100 },
        work_area: None, scale, refresh_rate: 60.0, is_primary: left == 0,
    };
    let layout = Layout::new(&[monitor(0, "A", 1.0), monitor(120, "B", 2.0)]).unwrap();
    for (x, pixel) in [(0, 0), (99, 99), (100, 99), (109, 99), (110, 120), (121, 121), (240, 219)] {
        let frame = layout.frame_of(Rect { left: pixel, top: 5, right: pixel, bottom: 5 }).unwrap();
        assert_eq!(layout.location(x, 5), Some((frame.x, frame.y)));
    }
}
