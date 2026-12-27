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

#[test]
fn equal_distances_keep_row_order_across_the_date_line() {
    let camera = Camera { x: 0.0, y: 0.5, zoom: 3.0 };
    for side in [512.0, 1024.0, 1536.0] {
        let tiles = camera.tiles(Size { width: side, height: side });
        assert_eq!(tiles.len(), (side / 256.0).powi(2) as usize);
        let nearest = tiles[..4].iter().map(|t| (t.x, t.y)).collect::<Vec<_>>();
        assert_eq!(nearest, [(7, 3), (0, 3), (7, 4), (0, 4)]);
        assert_eq!(tiles[0].origin.x, side / 2.0 - 256.0);
        assert_eq!(tiles[1].origin.x, side / 2.0);
    }
}

#[test]
fn clipped_rows_keep_the_tile_limit() {
    let size = Size { width: 256_000_256.0, height: f64::MIN_POSITIVE };
    assert!(Camera { x: 0.0, y: -1.0, zoom: 0.0 }.tiles(size).is_empty());
}
