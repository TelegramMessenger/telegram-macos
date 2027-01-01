#![forbid(unsafe_code)]

use telegram_canvas_strokes::{arrow_head, dense_points, marker_stamps};

#[test]
fn incomplete_strokes() {
    assert!(marker_stamps(&[], 16.0).is_empty());
    assert_eq!(marker_stamps(&[[3.0, 4.0]], 16.0), [[3.0, 4.0]]);
    for points in [&[][..], &[[0.0, 0.0], [10.0, 0.0]], &[[5.0, 5.0]; 7]] {
        assert_eq!(arrow_head(points, 2.0, 200.0, 100.0), None);
    }
}

#[test]
fn one_drag_event_draws_both_wings_of_a_long_arrow() {
    let start = [400.0, 400.0];
    let tip = [520.0, 460.0];
    let line_width = 2.0 * f64::from_bits(0x402c_3958_1062_4dd4);
    let [left, end, right] = arrow_head(&[start, tip], line_width, 1600.0, 1200.0).unwrap();

    assert_eq!(end, tip);
    for wing in [left, right] {
        let dx = wing[0] - tip[0];
        let dy = wing[1] - tip[1];
        assert!((dx.hypot(dy) - 3.0 * line_width).abs() < 1e-10);
        assert!(120.0 * dx + 60.0 * dy < 0.0);
    }
    assert!(120.0 * (left[1] - tip[1]) - 60.0 * (left[0] - tip[0]) > 0.0);
    assert!(120.0 * (right[1] - tip[1]) - 60.0 * (right[0] - tip[0]) < 0.0);
    assert!(arrow_head(&[start, [460.0, 400.0]], line_width, 1600.0, 1200.0).is_none());
}

#[test]
fn one_drag_event_leaves_a_continuous_marker_line() {
    let points = [[400., 400.], [520., 460.]];
    for weight in [8., 32.] {
        let stamps = marker_stamps(&points, weight);
        assert_eq!(stamps.first(), Some(&points[0]));
        assert_eq!(stamps.last(), Some(&points[1]));
        for pair in stamps.windows(2) {
            let dx = pair[1][0] - pair[0][0];
            let dy = pair[1][1] - pair[0][1];
            assert!(dx.hypot(dy) <= weight, "gap between {pair:?}");
            assert!((dx - 2. * dy).abs() < 1e-10);
        }
    }
}

#[test]
fn marker_includes_the_spacing_boundary() {
    let pair = [[0.0, 0.0], [3.0, 4.0]];
    assert_eq!(marker_stamps(&pair, 80.0), pair);
    assert_eq!(marker_stamps(&pair, 80.0_f64.next_up()), pair[..1]);
    assert_eq!(marker_stamps(&[[0.0, 0.0], [0.75, 0.0]], 8.0), pair[..1]);
}

#[test]
fn marker_filters_the_curve_and_then_the_endpoint() {
    let points = [[0.0, 0.0], [10.0, 10.0], [20.0, 0.0]];
    assert_eq!(
        marker_stamps(&points, 160.0),
        [[0.0, 0.0], [8.75, 6.25], [20.0, 0.0]]
    );
    let long = [[0.0, 0.0], [500.0, 0.0], [1000.0, 0.0]];
    let stamps = marker_stamps(&long, 8.0);
    let mut remaining = stamps.iter();
    for sample in dense_points(&long) {
        assert!(remaining.any(|&stamp| stamp == sample));
    }
    for pair in stamps.windows(2) {
        let gap = pair[1][0] - pair[0][0];
        assert!(gap >= 1.0 && gap * 0.55_f64.sin() <= 8.0 * 15.0 / 48.0);
    }
}

const MARKER_WIDTH: f64 = 42.1134358974359;

fn swipe(angle: f64, end: f64) -> [[f64; 2]; 4] {
    [0.0, 25.0, 60.0, end].map(|d| [139.0 + d * angle.cos(), 100.0 + d * angle.sin()])
}

fn original_stamps(points: &[[f64; 2]]) -> Vec<[f64; 2]> {
    let mut stamps: Vec<[f64; 2]> = Vec::new();
    for p in dense_points(points) {
        if stamps
            .last()
            .is_none_or(|last| (p[0] - last[0]).hypot(p[1] - last[1]) >= MARKER_WIDTH / 16.0)
        {
            stamps.push(p);
        }
    }
    stamps
}

#[test]
fn vertical_marker_reaches_the_tip_without_a_darker_tail() {
    let points = [[139., 100.], [139., 125.], [139., 160.], [139., 200.]];
    let stamps = marker_stamps(&points, MARKER_WIDTH);
    let reach = MARKER_WIDTH * 15.0 / 48.0 / 0.55_f64.cos();
    assert_eq!(stamps.last(), points.last());
    for pair in stamps.windows(2) {
        assert!(pair[1][1] - pair[0][1] <= reach, "detached bar: {pair:?}");
    }
    let coverage = |y: f64| {
        stamps
            .iter()
            .filter(|p| (p[1] - y).abs() < reach / 2.0)
            .count()
    };
    let peak = |start| {
        (start..start + 15)
            .map(|y| coverage(y as f64))
            .max()
            .unwrap()
    };
    assert!(peak(178) <= peak(145));
    let original = original_stamps(&points);
    let join = original.len() - 2;
    assert_eq!(stamps[..=join], original[..=join]);
    let previous = stamps[join][1] - stamps[join - 1][1];
    for pair in stamps[join..].windows(2) {
        assert!(((pair[1][1] - pair[0][1]) / previous - 1.0).abs() < 0.05);
    }
}

#[test]
fn marker_only_joins_gaps_that_the_tilted_brush_cannot_span() {
    let along = -0.55;
    let across = along + std::f64::consts::FRAC_PI_2;
    for (angle, end, reach) in [
        (0.0, 120.0, 15.0 / 0.55_f64.sin()),
        (along, 136.0, 44.0),
        (across, 100.0, 15.0),
    ] {
        let points = swipe(angle, end);
        let stamps = marker_stamps(&points, MARKER_WIDTH);
        assert_eq!(stamps.last(), points.last());
        for pair in stamps.windows(2) {
            let gap = (pair[1][0] - pair[0][0]).hypot(pair[1][1] - pair[0][1]);
            assert!(gap <= reach * MARKER_WIDTH / 48.0, "{angle}: {pair:?}");
        }
    }
    for (angle, end) in [(0.0, 100.0), (along, 120.0), (across, 80.0)] {
        let points = swipe(angle, end);
        assert_eq!(
            marker_stamps(&points, MARKER_WIDTH),
            original_stamps(&points)
        );
    }
}

#[test]
fn three_input_points_need_more_than_two_curve_steps() {
    let head = |middle| arrow_head(&[[0.0, 0.0], [middle, 0.0], [8.0, 0.0]], 2.0, 200.0, 100.0);
    assert!(head(2.0).is_none());
    assert!(head(3.999).is_none());
    assert_eq!(head(4.0).unwrap()[1], [8.0, 0.0]);
}

#[test]
fn arrow_needs_a_strictly_more_distant_sample() {
    let head = |x| {
        arrow_head(
            &[[0.0, 0.0], [4.0, 0.0], [5.0, 0.0], [x, 0.0]],
            2.0,
            200.0,
            100.0,
        )
    };
    assert!(head(5.0).is_none());
    assert_eq!(head(5.125).unwrap()[1], [5.125, 0.0]);
}

#[test]
fn thick_arrow_on_a_large_photo() {
    let points: Vec<_> = (0..=100).map(|i| [22.0 * f64::from(i), 0.0]).collect();
    let [left, tip, right] = arrow_head(&points, 320.0, 4032.0, 3024.0).unwrap();
    assert_eq!(tip, [2200.0, 0.0]);
    assert!((left[0] - (2200.0 - 960.0 * 0.45_f64.cos())).abs() < 1e-10);
    assert!(left[1] > 0.0 && right[1] < 0.0);
    for p in [left, right] {
        assert!(((p[0] - tip[0]).hypot(p[1]) - 960.0).abs() < 1e-10);
    }
}

#[test]
fn arrow_keeps_the_segment_crossing_into_the_tip() {
    let points = [[12.0, 0.0], [0.0, 4.9], [0.0, 4.9], [0.0, 0.0]];
    let [left, tip, right] = arrow_head(&points, 1.0, 100.0, 100.0).unwrap();
    assert_eq!(tip, [0.0, 0.0]);
    assert!(left[1] > 0.0 && right[1] > 0.0);
}

#[test]
fn arrow_checks_rounded_samples_at_large_coordinates() {
    let t = (1_u64 << 53) as f64;
    let points = [[t - 4.0, t - 2.0], [t + 4.0, t + 2.0], [t, t + 4.0], [t, t]];
    assert!(arrow_head(&points, 1.0, 100.0, 100.0).is_some());
}
