#![forbid(unsafe_code)]

mod geometry;

pub use geometry::{CanvasTransform, dense_points, mid_point, normalized_mid};

pub type Point = [f64; 2];

fn midpoint(a: Point, b: Point) -> Point {
    [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]
}

fn distance(a: Point, b: Point) -> f64 {
    (a[0] - b[0]).hypot(a[1] - b[1])
}

fn spaced(a: Point, b: Point, step: f64) -> bool {
    let dx = (a[0] - b[0]).abs();
    let dy = (a[1] - b[1]).abs();
    dx >= step || dy >= step || (dx + dy >= step && dx.hypot(dy) >= step)
}

fn segment(
    points: &[Point],
    i: usize,
) -> impl DoubleEndedIterator<Item = Point> + ExactSizeIterator {
    let control = points[i];
    let start = if i == 1 {
        points[0]
    } else {
        midpoint(points[i - 1], control)
    };
    let end = midpoint(control, points[i + 1]);
    let squared = |p: Point| (p[0] - control[0]).powi(2) + (p[1] - control[1]).powi(2);
    let steps = if squared(start) + squared(end) < 16.0 {
        2
    } else {
        let length = distance(control, start) + distance(end, control);
        ((length / 2.0) as usize).clamp(2, 48)
    };
    (1..steps + 1).map(move |step| {
        let t = step as f64 / steps as f64;
        let u = 1.0 - t;
        let a = u * u;
        let b = 2.0 * u * t;
        let c = t * t;
        [
            a * start[0] + b * control[0] + c * end[0],
            a * start[1] + b * control[1] + c * end[1],
        ]
    })
}

pub fn marker_stamps(points: &[Point], weight: f64) -> Vec<Point> {
    let mut stamps = Vec::with_capacity(points.len());
    let Some(&first) = points.first() else {
        return stamps;
    };
    let step = (weight / 16.0).max(1.0);
    stamps.push(first);
    let mut last = first;
    let samples = (1..points.len() - 1).flat_map(|i| segment(points, i));
    samples.chain(points.last().copied()).for_each(|point| {
        if spaced(point, last, step) {
            stamps.push(point);
            last = point;
        }
    });
    stamps
}

pub fn arrow_head(
    points: &[Point],
    line_width: f64,
    canvas_width: f64,
    canvas_height: f64,
) -> Option<[Point; 3]> {
    if points.len() < 3 || (points.len() == 3 && segment(points, 1).len() == 2) {
        return None;
    }
    let tip = *points.last()?;
    let length = (canvas_width.max(canvas_height) * 0.02)
        .max(10.0)
        .max(line_width * 3.0);
    let samples = (1..points.len() - 1).flat_map(|i| segment(points, i));
    let origin = samples
        .rev()
        .chain([points[0]])
        .find(|&p| distance(p, tip) > length * 0.5)?;
    let angle = (tip[1] - origin[1]).atan2(tip[0] - origin[0]) + std::f64::consts::PI;
    let wing = |a: f64| [tip[0] + length * a.cos(), tip[1] + length * a.sin()];
    Some([wing(angle - 0.45), tip, wing(angle + 0.45)])
}
