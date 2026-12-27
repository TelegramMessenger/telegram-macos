use crate::{Point, segment};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CanvasTransform {
    pub width: f64,
    pub height: f64,
    pub radians: f64,
    original: [f64; 2],
    flipped: bool,
    cosine: f64,
    sine: f64,
}

impl CanvasTransform {
    pub fn new(width: f64, height: f64, angle: f64, flipped: bool) -> Self {
        let radians = angle * std::f64::consts::PI / 180.0;
        let (cosine, sine) = (radians.cos(), radians.sin());
        Self {
            width: (width * cosine).abs() + (height * sine).abs(),
            height: (width * sine).abs() + (height * cosine).abs(),
            radians,
            original: [width, height],
            flipped,
            cosine,
            sine,
        }
    }

    pub fn apply(&self, [x, y]: Point) -> Point {
        let x = if self.flipped {
            self.original[0] - x
        } else {
            x
        } - self.original[0] / 2.0;
        let y = y - self.original[1] / 2.0;
        [
            x * self.cosine - y * self.sine + self.width / 2.0,
            x * self.sine + y * self.cosine + self.height / 2.0,
        ]
    }
}

pub fn mid_point(start: Point, end: Point, mid: Point) -> Point {
    let (dx, dy) = (end[0] - start[0], end[1] - start[1]);
    let distance = dx.hypot(dy);
    let angle = dy.atan2(dx);
    let along = [
        start[0] + distance * mid[0] * angle.cos(),
        start[1] + distance * mid[0] * angle.sin(),
    ];
    let perpendicular = angle + std::f64::consts::PI * 0.5;
    [
        along[0] + distance * mid[1] * perpendicular.cos(),
        along[1] + distance * mid[1] * perpendicular.sin(),
    ]
}

/// The place of `mid_point` along the line from `start` to `end`, and its height over the line.
pub fn normalized_mid(start: Point, end: Point, mid_point: Point) -> Point {
    let (dx, dy) = (end[0] - start[0], end[1] - start[1]);
    let length = dx.hypot(dy);
    let distance = if length >= 0.001 { length } else { 0.001 };
    let t =
        ((mid_point[0] - start[0]) * dx + (mid_point[1] - start[1]) * dy) / (distance * distance);
    let foot = [start[0] + dx * t, start[1] + dy * t];
    let height = (mid_point[0] - foot[0]).hypot(mid_point[1] - foot[1]) / distance;
    let cross = dx * (mid_point[1] - start[1]) - dy * (mid_point[0] - start[0]);
    [t, if cross < 0.0 { -height } else { height }]
}

/// The points of the smooth line that is drawn through `points`.
pub fn dense_points(points: &[Point]) -> Vec<Point> {
    if points.len() <= 2 {
        return points.to_vec();
    }
    let mut result = Vec::with_capacity(points.len() * 8);
    result.push(points[0]);
    for i in 1..points.len() - 1 {
        result.extend(segment(&|j| points[j], i));
    }
    result.extend(points.last());
    result
}
