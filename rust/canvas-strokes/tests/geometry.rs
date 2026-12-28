#![forbid(unsafe_code)]

use telegram_canvas_strokes::{CanvasTransform, dense_points, mid_point, normalized_mid};

fn near(a: [f64; 2], b: [f64; 2]) {
    assert!(
        (a[0] - b[0]).abs() < 1e-9 && (a[1] - b[1]).abs() < 1e-9,
        "{a:?} {b:?}"
    );
}

#[test]
fn the_canvas_is_turned_and_flipped() {
    let same = CanvasTransform::new(200.0, 100.0, 0.0, false);
    near([same.width, same.height], [200.0, 100.0]);
    near(same.apply([40.0, 25.0]), [40.0, 25.0]);
    let turned = CanvasTransform::new(200.0, 100.0, 90.0, false);
    near([turned.width, turned.height], [100.0, 200.0]);
    near(turned.apply([0.0, 0.0]), [100.0, 0.0]);
    let flipped = CanvasTransform::new(200.0, 100.0, 0.0, true);
    near(flipped.apply([40.0, 25.0]), [160.0, 25.0]);
}

#[test]
fn the_middle_of_a_curve_goes_there_and_back() {
    let (start, end) = ([10.0, 20.0], [110.0, 20.0]);
    for (mid, place) in [([0.5, 0.25], [60.0, 45.0]), ([0.3, -0.2], [40.0, 0.0])] {
        near(mid_point(start, end, mid), place);
        near(normalized_mid(start, end, place), mid);
    }
    near(
        normalized_mid([5.0, 5.0], [5.0, 5.0], [5.0, 5.0]),
        [0.0, 0.0],
    );
}

#[test]
fn short_lines_stay_and_long_parts_have_at_most_48_steps() {
    for points in [&[][..], &[[3.0, 4.0]], &[[0.0, 0.0], [10.0, 0.0]]] {
        assert_eq!(dense_points(points), points);
    }
    assert_eq!(
        dense_points(&[[0.0, 0.0], [1.0, 0.0], [2.0, 0.0]]),
        [[0.0, 0.0], [0.875, 0.0], [1.5, 0.0], [2.0, 0.0]]
    );
    let curve = dense_points(&[[0.0, 0.0], [10.0, 10.0], [20.0, 0.0]]);
    assert!(curve.len() > 4);
    assert_eq!(curve.first(), Some(&[0.0, 0.0]));
    assert_eq!(curve.last(), Some(&[20.0, 0.0]));
    assert!(curve.iter().any(|point| point[1] > 4.0));
    let long = dense_points(&[[0.0, 0.0], [500.0, 0.0], [1000.0, 0.0]]);
    assert_eq!(long.len(), 50);
}
