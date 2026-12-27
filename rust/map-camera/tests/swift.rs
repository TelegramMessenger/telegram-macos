mod common;

use telegram_map_camera::{Camera, Size};

#[test]
fn answers_recorded_from_the_swift_of_the_app() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once(" => ").expect("a case and its answer");
        assert_eq!(common::answer(case), expected, "{case}");
        count += 1;
    }
    assert!(count >= 100);
}

#[test]
fn numbers_that_name_no_tiles_give_none() {
    let size = Size { width: f64::INFINITY, height: 100.0 };
    assert!(Camera::default().tiles(size).is_empty());
    let size = Size { width: 100.0, height: 100.0 };
    for camera in [Camera { x: f64::NAN, y: 0.5, zoom: 3.0 }, Camera { x: 1e300, y: 0.5, zoom: 3.0 }] {
        assert!(camera.tiles(size).is_empty());
    }
    assert!(Camera::default().tiles(Size { width: 1e12, height: 1e12 }).is_empty());
    for width in [1e9, 1e12] {
        assert!(Camera::default().tiles(Size { width, height: 1.0 }).is_empty());
    }
}
