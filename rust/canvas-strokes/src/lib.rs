#![forbid(unsafe_code)]

pub mod manipulation;
mod geometry;

pub use geometry::{CanvasTransform, dense_points, mid_point, normalized_mid};

pub type Point = [f64; 2];

fn midpoint(a: Point, b: Point) -> Point {
    [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]
}

fn distance(a: Point, b: Point) -> f64 {
    (a[0] - b[0]).hypot(a[1] - b[1])
}

#[inline(always)]
fn spaced_fast(a: Point, b: Point, step: f64, bounded: bool, s2_lo: f64, s2_hi: f64) -> bool {
    let dx = a[0] - b[0];
    let dy = a[1] - b[1];
    if bounded {
        let d2 = dx * dx + dy * dy;
        if d2 > s2_hi {
            return true;
        }
        if d2 < s2_lo {
            return false;
        }
    }
    dx.hypot(dy) >= step
}

fn segment_steps(start: Point, control: Point, end: Point) -> usize {
    let squared = |p: Point| (p[0] - control[0]).powi(2) + (p[1] - control[1]).powi(2);
    let s0 = squared(start);
    let s1 = squared(end);
    if s0 + s1 < 16.0 {
        2
    } else if s0 + s1 <= 1e290 {
        let approx = (s0.sqrt() + s1.sqrt()) * 0.5;
        if approx >= 49.0 {
            48
        } else {
            let floor = approx.floor();
            if (approx - floor).min(floor + 1.0 - approx) > 1e-9 {
                (floor as usize).clamp(2, 48)
            } else {
                let length = distance(control, start) + distance(end, control);
                ((length / 2.0) as usize).clamp(2, 48)
            }
        }
    } else {
        let length = distance(control, start) + distance(end, control);
        ((length / 2.0) as usize).clamp(2, 48)
    }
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
    let steps = segment_steps(start, control, end);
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

pub fn marker_stamps_each(points: &[Point], weight: f64, mut emit: impl FnMut(Point)) {
    let Some(&first) = points.first() else {
        return;
    };
    let step = (weight / 16.0).max(1.0);
    let bounded = (1e-150..=1e150).contains(&step);
    let s2 = step * step;
    let s2_lo = s2 * (1.0 - 1e-12);
    let s2_hi = s2 * (1.0 + 1e-12);
    emit(first);
    let mut last = first;
    if points.len() > 2 {
        let mut start = first;
        let mut samples = [[0.0; 2]; 48];
        for i in 1..points.len() - 1 {
            let control = points[i];
            let end = midpoint(control, points[i + 1]);
            let steps = segment_steps(start, control, end);
            let denom = steps as f64;
            for s in 0..steps {
                let t = (s + 1) as f64 / denom;
                let u = 1.0 - t;
                let a = u * u;
                let b = 2.0 * u * t;
                let c = t * t;
                samples[s] = [
                    a * start[0] + b * control[0] + c * end[0],
                    a * start[1] + b * control[1] + c * end[1],
                ];
            }
            for &point in &samples[..steps] {
                if spaced_fast(point, last, step, bounded, s2_lo, s2_hi) {
                    emit(point);
                    last = point;
                }
            }
            start = end;
        }
    }
    if let Some(&tip) = points.last()
        && spaced_fast(tip, last, step, bounded, s2_lo, s2_hi)
    {
        emit(tip);
    }
}

pub fn marker_stamps(points: &[Point], weight: f64) -> Vec<Point> {
    let mut stamps = Vec::with_capacity(points.len().saturating_mul(4));
    marker_stamps_each(points, weight, |p| stamps.push(p));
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
