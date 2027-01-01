#![forbid(unsafe_code)]

mod geometry;
pub mod manipulation;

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
    point: &impl Fn(usize) -> Point,
    i: usize,
) -> impl DoubleEndedIterator<Item = Point> + ExactSizeIterator {
    let control = point(i);
    let start = if i == 1 {
        point(0)
    } else {
        midpoint(point(i - 1), control)
    };
    let end = midpoint(control, point(i + 1));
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

fn marker_intervals(dx: f64, dy: f64, weight: f64) -> usize {
    let core = weight * 14.0 / 48.0;
    if dx * dx + dy * dy <= core * core {
        return 1;
    }
    let (sin, cos) = (-0.55_f64).sin_cos();
    let along = dx * cos + dy * sin;
    let across = dy * cos - dx * sin;
    let scale = 48.0 / weight;
    let x = along.abs() * scale;
    let y = across.abs() * scale;
    let brush_overlap = if along * across >= 0.0 {
        [
            (44., 0.),
            (42., 8.),
            (37., 12.),
            (30., 14.),
            (17., 15.),
            (0., 14.4),
        ]
    } else {
        [
            (44., 0.),
            (41., 8.),
            (34., 12.),
            (26., 13.),
            (10., 14.),
            (0., 14.4),
        ]
    };
    let mut intervals = 1.0_f64;
    for edge in brush_overlap.windows(2) {
        let (x0, y0) = edge[0];
        let (x1, y1) = edge[1];
        let projection = x * (y1 - y0) + y * (x0 - x1);
        let reach = x0 * y1 - x1 * y0;
        intervals = intervals.max(projection / reach);
    }
    intervals.ceil() as usize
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
    if let &[_, tip] = points {
        let length = distance(first, tip);
        if length >= step {
            let intervals = ((length / step) as usize).min(1023);
            for i in 1..intervals {
                let t = i as f64 / intervals as f64;
                emit([first[0] + (tip[0] - first[0]) * t, first[1] + (tip[1] - first[1]) * t]);
            }
            emit(tip);
        }
        return;
    }
    let mut previous = first;
    let mut join = |from: Point, to: Point| {
        let dx = to[0] - from[0];
        let dy = to[1] - from[1];
        let minimum = marker_intervals(dx, dy, weight);
        let mut penultimate = from;
        if minimum > 1 {
            let length = dx.hypot(dy);
            let spacing = distance(previous, from);
            let intervals = if spacing > 0.0 {
                minimum.max((length / spacing) as usize)
            } else {
                minimum
            };
            let intervals = intervals.min((length / step) as usize).min(1023);
            for i in 1..intervals {
                let t = i as f64 / intervals as f64;
                penultimate = [from[0] + dx * t, from[1] + dy * t];
                emit(penultimate);
            }
        }
        previous = penultimate;
        emit(to);
    };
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
                    join(last, point);
                    last = point;
                }
            }
            start = end;
        }
    }
    if let Some(&tip) = points.last()
        && spaced_fast(tip, last, step, bounded, s2_lo, s2_hi)
    {
        join(last, tip);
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
    arrow_head_by(
        points.len(),
        |i| points[i],
        line_width,
        canvas_width,
        canvas_height,
    )
}

pub fn arrow_head_by(
    count: usize,
    point: impl Fn(usize) -> Point,
    line_width: f64,
    canvas_width: f64,
    canvas_height: f64,
) -> Option<[Point; 3]> {
    if count < 2 || (count == 3 && segment(&point, 1).len() == 2) {
        return None;
    }
    let tip = point(count - 1);
    let length = (canvas_width.max(canvas_height) * 0.02)
        .max(10.0)
        .max(line_width * 3.0);
    if count == 2 && distance(point(0), tip) <= length {
        return None;
    }
    let radius = length * 0.5;
    let extent = tip[0].abs().max(tip[1].abs()) + radius;
    let mut tail = count - 1;
    if extent <= f64::MAX / 4.0 {
        let inner = radius - extent * (32.0 * f64::EPSILON);
        while tail > 0 && distance(point(tail - 1), tip) < inner {
            tail -= 1;
        }
    }
    let end = (tail + 1).min(count - 1);
    let samples = (1..end).rev().flat_map(|i| segment(&point, i).rev());
    let origin = samples
        .chain(std::iter::once_with(|| point(0)))
        .find(|&p| distance(p, tip) > radius)?;
    let angle = (tip[1] - origin[1]).atan2(tip[0] - origin[0]) + std::f64::consts::PI;
    let wing = |a: f64| [tip[0] + length * a.cos(), tip[1] + length * a.sin()];
    Some([wing(angle - 0.45), tip, wing(angle + 0.45)])
}
