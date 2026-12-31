use std::f64::consts::PI;
use telegram_canvas_editing::{Viewport, line_width, stroke_width};
use telegram_canvas_strokes::manipulation::{self, Placement, Resize};
use telegram_canvas_strokes::{CanvasTransform, arrow_head, marker_stamps, mid_point, normalized_mid};

fn near(a: f64, b: f64) {
    assert!((a - b).abs() < 1e-9, "{a} is not {b}");
}

fn at(a: [f64; 2], x: f64, y: f64) {
    near(a[0], x);
    near(a[1], y);
}

fn apart(a: [f64; 2], b: [f64; 2]) -> f64 {
    (a[0] - b[0]).hypot(a[1] - b[1])
}

fn placement(rotation: f64, scale: f64) -> Placement {
    Placement { origin: [10.0, 20.0], view_scale: 0.5, position: [100.0, 200.0], rotation, scale }
}

#[test]
fn rotation_and_flip_canvas_transform() {
    let identity = CanvasTransform::new(200.0, 100.0, 0.0, false);
    at([identity.width, identity.height], 200.0, 100.0);
    near(identity.radians, 0.0);
    at(identity.apply([40.0, 25.0]), 40.0, 25.0);
    let turned = CanvasTransform::new(200.0, 100.0, 90.0, false);
    at([turned.width, turned.height], 100.0, 200.0);
    at(turned.apply([0.0, 0.0]), 100.0, 0.0);
    at(CanvasTransform::new(200.0, 100.0, 0.0, true).apply([40.0, 25.0]), 160.0, 25.0);
}

#[test]
fn vector_mid_point_round_trip_both_sides() {
    let (start, end) = ([10.0, 20.0], [110.0, 20.0]);
    let up = mid_point(start, end, [0.5, 0.25]);
    at(up, 60.0, 45.0);
    at(normalized_mid(start, end, up), 0.5, 0.25);
    let down = mid_point(start, end, [0.3, -0.2]);
    at(down, 40.0, 0.0);
    at(normalized_mid(start, end, down), 0.3, -0.2);
}

#[test]
fn degenerate_vector_uses_safe_minimum_distance() {
    at(normalized_mid([5.0, 5.0], [5.0, 5.0], [5.0, 5.0]), 0.0, 0.0);
}

#[test]
fn arrow_head_geometry_and_edge_cases() {
    let line = |step: f64| [[0.0, 0.0], [step, 0.0], [2.0 * step, 0.0]];
    assert!(arrow_head(&[], 2.0, 100.0, 100.0).is_none());
    assert!(arrow_head(&[[0.0, 0.0], [10.0, 0.0]], 2.0, 100.0, 100.0).is_none());
    assert_eq!(arrow_head(&[[0.0, 0.0], [50.0, 0.0]], 2.0, 100.0, 100.0).unwrap()[1], [50.0, 0.0]);
    assert!(arrow_head(&[[5.0, 5.0]; 3], 2.0, 100.0, 100.0).is_none());
    assert!(arrow_head(&line(2.0), 2.0, 100.0, 100.0).is_none());
    let [a, tip, b] = arrow_head(&line(50.0), 2.0, 200.0, 100.0).unwrap();
    at(tip, 100.0, 0.0);
    near(apart(a, tip), 10.0);
    near(apart(b, tip), 10.0);
    at(a, 100.0 + 10.0 * (PI - 0.45).cos(), 10.0 * (PI - 0.45).sin());
    at(b, 100.0 + 10.0 * (PI + 0.45).cos(), 10.0 * (PI + 0.45).sin());
    let [a, tip, _] = arrow_head(&line(100.0), 2.0, 1000.0, 500.0).unwrap();
    near(apart(a, tip), 20.0);
    let [a, tip, _] = arrow_head(&line(100.0), 12.0, 500.0, 500.0).unwrap();
    near(apart(a, tip), 36.0);
}

#[test]
fn a_thick_arrow_on_a_large_photo_keeps_its_head() {
    let stroke: Vec<[f64; 2]> = (0..=100).map(|i| [22.0 * f64::from(i), 0.0]).collect();
    let [a, tip, _] = arrow_head(&stroke, 320.0, 4032.0, 3024.0).unwrap();
    near(apart(a, tip), 960.0);
    near(a[0], 2200.0 - 960.0 * 0.45_f64.cos());
}

#[test]
fn marker_stamps_spacing_and_brush_alpha_clamping() {
    assert!(marker_stamps(&[], 16.0).is_empty());
    let line = [[0.0, 0.0], [10.0, 0.0], [20.0, 0.0]];
    let (fine, coarse) = (marker_stamps(&line, 8.0), marker_stamps(&line, 160.0));
    assert!(fine.len() > coarse.len());
    near(coarse[0][0], 0.0);
    assert!(coarse.windows(2).all(|p| apart(p[0], p[1]) >= 10.0 - 1e-9));
    assert!(fine.windows(2).all(|p| apart(p[0], p[1]) >= 1.0 - 1e-9));
}

#[test]
fn placement_scales_turns_and_moves_in_that_order() {
    at(placement(0.0, 1.0).canvas([100.0, 200.0]), 60.0, 120.0);
    at(placement(0.0, 2.0).apply([10.0, 0.0]), 70.0, 120.0);
    at(placement(PI / 2.0, 2.0).apply([10.0, 0.0]), 60.0, 130.0);
}

#[test]
fn edge_handles_keep_their_inset_in_screen_points() {
    for scale in [0.5, 1.0, 4.0] {
        let handles = placement(0.0, scale).edge_handles([40.0, 20.0], 15.0);
        at(handles[0], 60.0 - 10.0 * scale - 15.0, 120.0);
        at(handles[1], 60.0 + 10.0 * scale + 15.0, 120.0);
    }
    at(placement(0.0, 4.0).outline([40.0, 20.0], 15.0), 110.0, 70.0);
}

#[test]
fn resize_handles_go_row_by_row_without_the_center() {
    let handles = placement(0.0, 1.0).resize_handles([40.0, 20.0]);
    assert_eq!(handles.map(|(d, _)| d[0]), [-1, 0, 1, -1, 1, -1, 0, 1]);
    assert_eq!(handles.map(|(d, _)| d[1]), [-1, -1, -1, 0, 0, 1, 1, 1]);
    at(handles[0].1, 50.0, 115.0);
    at(handles[7].1, 70.0, 125.0);
}

#[test]
fn tail_handle_starts_at_the_bottom_edge() {
    let size = [40.0, 20.0];
    at(placement(0.0, 1.0).tail_handle(size, [0.25, 6.0], false), 55.0, 128.0);
    at(placement(0.0, 1.0).tail_handle(size, [0.25, 6.0], true), 65.0, 128.0);
    at(manipulation::tail([-10.0, 16.0], size), 0.25, 6.0);
    at(manipulation::tail([-90.0, -3.0], size), 0.0, 0.0);
    at(manipulation::tail([90.0, 300.0], size), 1.0, 20.0);
    at(manipulation::tail([0.0, 0.0], [0.0, 0.0]), 0.0, 0.0);
}

#[test]
fn move_snaps_each_axis_to_the_middle_on_its_own() {
    let view = Viewport::new([500.0, 500.0], [1000.0, 1000.0]);
    let moved = |offset| manipulation::moved([400.0, 100.0], offset, view.image, view.size[0], view.scale());
    let close = moved([81.0, 0.0]);
    at(close.position, 500.0, 100.0);
    assert!(close.snaps_x && !close.snaps_y);
    let edge = moved([80.0, 385.0]);
    at(edge.position, 480.0, 500.0);
    assert!(!edge.snaps_x && edge.snaps_y);
}

#[test]
fn turn_scales_by_distance_and_snaps_to_eighths_of_a_turn() {
    let (center, start) = ([50.0, 50.0], [60.0, 50.0]);
    let snapped = manipulation::turned(1.0, 0.0, center, start, [50.5, 70.0]);
    assert!(snapped.snaps);
    near(snapped.rotation, PI / 2.0);
    assert!((snapped.scale - 2.0).abs() < 1e-3);
    let free = manipulation::turned(1.0, 0.2, center, start, start);
    assert!(!free.snaps);
    near(free.rotation, 0.2);
    near(manipulation::turned(1.0, 0.0, center, start, center).scale, 0.05);
}

fn resize(handle: [i8; 2], delta: [f64; 2], scale: f64, rotation: f64, minimum: f64, keeps_aspect: bool) -> Resize {
    Resize { handle, delta, scale, rotation, minimum, keeps_aspect }
}

#[test]
fn resize_holds_the_opposite_corner_in_place() {
    for rotation in [0.0, 0.4, -2.1] {
        let old =
            Placement { origin: [0.0, 0.0], view_scale: 1.0, position: [300.0, 300.0], rotation, scale: 1.5 };
        let (size, shift) =
            manipulation::resized([100.0, 60.0], resize([1, -1], [23.0, 11.0], 1.5, rotation, 5.0, false));
        let new = Placement { position: [300.0 + shift[0], 300.0 + shift[1]], ..old };
        let held = old.apply([-50.0, 30.0]);
        at(new.apply([-size[0] / 2.0, size[1] / 2.0]), held[0], held[1]);
    }
}

#[test]
fn resize_stops_at_the_minimum_and_leaves_the_other_side_alone() {
    let size = [100.0, 60.0];
    let (shrunk, shift) = manipulation::resized(size, resize([1, 0], [-500.0, 40.0], 1.0, 0.0, 30.0, false));
    at(shrunk, 30.0, 60.0);
    at(shift, -35.0, 0.0);
    at(manipulation::resized(size, resize([1, 1], [10.0, 80.0], 1.0, 0.0, 30.0, true)).0, 140.0, 140.0);
    at(manipulation::resized(size, resize([0, 1], [10.0, 20.0], 1.0, 0.0, 30.0, true)).0, 80.0, 80.0);
    at(manipulation::magnified(size, 0.4, 30.0), 40.0, 30.0);
    near(manipulation::minimum_side([800.0, 600.0]), 30.0);
}

#[test]
fn marker_and_pen_widths_across_normalized_range() {
    for (marker, normalized, width) in
        [(true, 0.0, 19.2), (true, 0.5, 96.0), (true, 1.0, 172.8), (false, 0.0, 3.84), (false, 0.5, 69.12), (false, 1.0, 134.4)]
    {
        near(stroke_width(marker, normalized, 1920.0, 1080.0), width);
    }
}

#[test]
fn tiny_canvas_keeps_minimum_widths() {
    assert_eq!([0.0, 0.5, 1.0].map(|n| stroke_width(true, n, 100.0, 50.0)), [10.0, 15.0, 20.0]);
    assert_eq!([0.0, 0.5, 1.0].map(|n| stroke_width(false, n, 100.0, 50.0)), [1.0, 5.5, 10.0]);
    assert_eq!(stroke_width(false, 0.0, 0.0, 0.0), 1.0);
    assert_eq!(line_width(0.5, 100.0, 50.0), 10.0);
}

#[test]
fn entity_line_width_and_unit_at_1920() {
    near(line_width(0.0, 1920.0, 1080.0), 19.2);
    near(line_width(0.5, 1920.0, 1080.0), 57.6);
    near(line_width(1.0, 1920.0, 1080.0), 96.0);
}

#[test]
fn swapped_axes_use_the_longer_side() {
    for marker in [true, false] {
        for n in [0.0, 0.25, 0.5, 1.0] {
            assert_eq!(stroke_width(marker, n, 1080.0, 1920.0), stroke_width(marker, n, 1920.0, 1080.0));
        }
    }
    assert_eq!(line_width(0.3, 50.0, 3000.0), line_width(0.3, 3000.0, 50.0));
}

#[test]
fn photo_shrinks_to_fit_and_never_grows() {
    let wide = Viewport::new([500.0, 500.0], [1000.0, 600.0]);
    at(wide.frame().size, 500.0, 300.0);
    at(wide.frame().origin, 0.0, 100.0);
    near(wide.scale(), 0.5);
    at(Viewport::new([500.0, 400.0], [600.0, 1000.0]).frame().size, 240.0, 400.0);
    let small = Viewport::new([500.0, 400.0], [100.0, 80.0]);
    at(small.frame().size, 100.0, 80.0);
    at(small.frame().origin, 200.0, 160.0);
    near(small.scale(), 1.0);
}

#[test]
fn empty_canvas_keeps_finite_geometry() {
    let empty = Viewport::new([0.0, 0.0], [800.0, 600.0]);
    assert!(empty.frame().origin.iter().all(|v| v.is_finite()) && empty.scale() > 0.0);
}

#[test]
fn reference_and_canvas_points_round_trip_at_every_zoom() {
    let mut view = Viewport::new([500.0, 500.0], [1000.0, 600.0]);
    for zoom in [1.0, 1.7, 3.0] {
        view.set_zoom(zoom, Some([120.0, 210.0]));
        at(view.canvas(view.reference([77.0, 133.0])), 77.0, 133.0);
    }
}

#[test]
fn zoom_keeps_the_point_under_the_anchor_and_stays_between_one_and_three() {
    let mut view = Viewport::new([500.0, 500.0], [1000.0, 1000.0]);
    let anchor = [200.0, 300.0];
    let held = view.reference(anchor);
    view.set_zoom(2.0, Some(anchor));
    at(view.reference(anchor), held[0], held[1]);
    view.set_zoom(9.0, Some(anchor));
    assert_eq!(view.zoom, 3.0);
    view.set_zoom(0.2, Some(anchor));
    assert_eq!(view.zoom, 1.0);
    at(view.frame().origin, 0.0, 0.0);
}

#[test]
fn scroll_stops_at_the_photo_edges() {
    let mut view = Viewport::new([500.0, 500.0], [1000.0, 1000.0]);
    view.set_zoom(2.0, None);
    at(view.frame().origin, -250.0, -250.0);
    view.scroll(40.0, -20.0);
    at(view.frame().origin, -210.0, -270.0);
    view.scroll(5000.0, -5000.0);
    at(view.frame().origin, 0.0, -500.0);
    view.scroll(-10.0, 10.0);
    at(view.frame().origin, -10.0, -490.0);
}

#[test]
fn an_axis_that_fits_stays_centered_while_the_other_scrolls() {
    let mut view = Viewport::new([500.0, 500.0], [1000.0, 200.0]);
    view.set_zoom(2.0, None);
    view.scroll(30.0, 30.0);
    at(view.frame().origin, -220.0, 150.0);
}
