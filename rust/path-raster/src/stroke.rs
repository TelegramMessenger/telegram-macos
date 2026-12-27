use crate::number::{least, length, most};
use crate::path::{Contours, Line, Point, area};
use std::borrow::Cow;
use std::f64::consts::PI;
use std::iter::{once, repeat};

const NEAR: f64 = 1e-9;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Cap {
    #[default]
    Butt,
    Round,
    Square,
}

impl From<i32> for Cap {
    fn from(value: i32) -> Self {
        match value {
            1 => Self::Round,
            2 => Self::Square,
            _ => Self::Butt,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Join {
    #[default]
    Miter,
    Round,
    Bevel,
}

impl From<i32> for Join {
    fn from(value: i32) -> Self {
        match value {
            0 => Self::Miter,
            1 => Self::Round,
            _ => Self::Bevel,
        }
    }
}

#[derive(Clone, Debug)]
pub struct Stroke {
    half: f64,
    miter_limit: f64,
    cap: Cap,
    join: Join,
    steps: f64,
    circle: Vec<Point>,
}

impl Stroke {
    pub fn new(width: f64, miter_limit: f64, cap: Cap, join: Join, tolerance: f64) -> Self {
        let half = width / 2.0;
        let steps = most(8.0, least(256.0, (PI / most(0.0, 1.0 - tolerance / half).acos()).ceil()));
        let circle = if cap == Cap::Round { arc([half, 0.0], 2.0 * PI, steps).collect() } else { Vec::new() };
        Self { half, miter_limit, cap, join, steps, circle }
    }

    pub fn outline(&self, line: Line<'_>, room: usize, pieces: &mut Contours) -> usize {
        let half = self.half;
        let is_finite = line.points.iter().all(|point| point[0].is_finite() && point[1].is_finite());
        if !(half > 0.0 && half.is_finite() && is_finite) {
            return 0;
        }
        let (points, smooth) = distinct(line);
        let Some((&first, &last)) = points.first().zip(points.last()) else { return 0 };
        if points.len() == 1 {
            return match self.cap {
                Cap::Butt => 0,
                Cap::Round => add(pieces, self.dot(first)),
                Cap::Square => {
                    let corners = [[-half, -half], [half, -half], [half, half], [-half, half]];
                    add(pieces, corners.map(|step| moved(first, step)))
                }
            };
        }
        let count = if line.is_closed { points.len() } else { points.len() - 1 };
        let next = |index: usize| points[if index + 1 == points.len() { 0 } else { index + 1 }];
        let way = |index: usize| {
            let step = [next(index)[0] - points[index][0], next(index)[1] - points[index][1]];
            let size = length(step);
            [step[0] / size, step[1] / size]
        };
        let (mut used, mut before) = (0, if line.is_closed { way(count - 1) } else { [0.0; 2] });
        for index in 0..count {
            if used > room {
                break;
            }
            let after = way(index);
            let side = [-after[1] * half, after[0] * half];
            let (mut from, mut to) = (points[index], next(index));
            if line.is_closed || index > 0 {
                used += self.corner(from, before, after, smooth.get(index).copied().unwrap_or_default(), pieces);
            }
            if !line.is_closed && self.cap == Cap::Square {
                if index == 0 {
                    from = [from[0] - after[0] * half, from[1] - after[1] * half];
                }
                if index == count - 1 {
                    to = moved(to, [after[0] * half, after[1] * half]);
                }
            }
            let back = |point: Point| [point[0] - side[0], point[1] - side[1]];
            used += add(pieces, [moved(from, side), moved(to, side), back(to), back(from)]);
            before = after;
        }
        if !line.is_closed && self.cap == Cap::Round {
            used += add(pieces, self.dot(first));
            used += add(pieces, self.dot(last));
        }
        used
    }

    fn dot(&self, center: Point) -> impl Iterator<Item = Point> {
        self.circle.iter().map(move |step| moved(center, *step))
    }

    fn corner(&self, point: Point, before: Point, after: Point, is_smooth: bool, pieces: &mut Contours) -> usize {
        let half = self.half;
        let cross = before[0] * after[1] - before[1] * after[0];
        let along = before[0] * after[0] + before[1] * after[1];
        if cross.abs() < 1e-12 && along > 0.0 {
            return 0;
        }
        let side = if cross > 0.0 { -half } else { half };
        let first = [-before[1] * side, before[0] * side];
        let second = [-after[1] * side, after[0] * side];
        if is_smooth || self.join == Join::Round {
            let sign = if cross > 0.0 { 1.0 } else { -1.0 };
            let steps = arc(first, sign * most(-1.0, least(1.0, along)).acos(), self.steps);
            return add(pieces, once(point).chain(steps.map(|step| moved(point, step))));
        }
        let is_sharp =
            self.join == Join::Miter && along > -1.0 + 1e-12 && (2.0 / (1.0 + along)).sqrt() <= self.miter_limit;
        if !is_sharp {
            return add(pieces, [point, moved(point, first), moved(point, second)]);
        }
        let middle = [first[0] + second[0], first[1] + second[1]];
        let share = 2.0 * half * half / (middle[0] * middle[0] + middle[1] * middle[1]);
        let tip = moved(point, [middle[0] * share, middle[1] * share]);
        add(pieces, [point, moved(point, first), tip, moved(point, second)])
    }
}

fn moved(point: Point, step: Point) -> Point {
    [point[0] + step[0], point[1] + step[1]]
}

fn add(pieces: &mut Contours, piece: impl IntoIterator<Item = Point>) -> usize {
    pieces.push(piece);
    let piece = pieces.last_mut();
    if area(piece) < 0.0 {
        piece.reverse();
    }
    piece.len()
}

fn distinct(line: Line<'_>) -> (Cow<'_, [Point]>, Cow<'_, [bool]>) {
    let distance = |a: Point, b: Point| length([a[0] - b[0], a[1] - b[1]]);
    let is_distinct = line.points.windows(2).all(|pair| distance(pair[1], pair[0]) > NEAR);
    let (mut points, mut smooth) = (Cow::Borrowed(line.points), Cow::Borrowed(line.inside_curve));
    if !is_distinct {
        let (mut kept, mut flags) = (Vec::<Point>::new(), Vec::new());
        for (point, flag) in line.points.iter().zip(line.inside_curve.iter().chain(repeat(&false))) {
            if kept.last().is_none_or(|last| distance(*point, *last) > NEAR) {
                kept.push(*point);
                flags.push(*flag);
            }
        }
        (points, smooth) = (Cow::Owned(kept), Cow::Owned(flags));
    }
    if line.is_closed && points.len() > 1 && distance(points[0], points[points.len() - 1]) <= NEAR {
        match &mut points {
            Cow::Borrowed(points) => *points = &points[..points.len() - 1],
            Cow::Owned(points) => drop(points.pop()),
        }
    }
    (points, smooth)
}

fn arc(start: Point, turn: f64, steps: f64) -> impl Iterator<Item = Point> {
    let count = most(1.0, (turn.abs() * steps / (2.0 * PI)).ceil()) as u32;
    (0..=count).map(move |step| {
        let angle = turn * f64::from(step) / f64::from(count);
        let (sine, cosine) = if step == 0 { (angle, 1.0) } else { (angle.sin(), angle.cos()) };
        [start[0] * cosine - start[1] * sine, start[0] * sine + start[1] * cosine]
    })
}
