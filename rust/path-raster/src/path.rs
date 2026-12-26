use crate::number::{least, length, most};
use std::iter::repeat_n;

pub type Point = [f64; 2];

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Contours {
    points: Vec<Point>,
    starts: Vec<usize>,
}

impl Contours {
    pub const fn new() -> Self {
        Self { points: Vec::new(), starts: Vec::new() }
    }

    pub fn from_parts(points: Vec<Point>, starts: Vec<usize>) -> Option<Self> {
        let is_whole = starts.first().map_or(points.is_empty(), |first| *first == 0);
        let is_ordered = starts.is_sorted() && starts.last().is_none_or(|last| *last <= points.len());
        (is_whole && is_ordered).then_some(Self { points, starts })
    }

    pub fn into_parts(self) -> (Vec<Point>, Vec<usize>) {
        (self.points, self.starts)
    }

    pub fn len(&self) -> usize {
        self.starts.len()
    }

    pub fn is_empty(&self) -> bool {
        self.starts.is_empty()
    }

    pub fn clear(&mut self) {
        self.points.clear();
        self.starts.clear();
    }

    pub fn push(&mut self, points: impl IntoIterator<Item = Point>) {
        self.starts.push(self.points.len());
        self.points.extend(points);
    }

    pub fn append(&mut self, other: &Self) {
        self.starts.extend(other.starts.iter().map(|start| start + self.points.len()));
        self.points.extend_from_slice(&other.points);
    }

    pub fn points(&self) -> &[Point] {
        &self.points
    }

    pub fn points_mut(&mut self) -> &mut [Point] {
        &mut self.points
    }

    pub fn get(&self, index: usize) -> Option<&[Point]> {
        let start = *self.starts.get(index)?;
        self.points.get(start..self.starts.get(index + 1).copied().unwrap_or(self.points.len()))
    }

    pub fn iter(&self) -> impl ExactSizeIterator<Item = &[Point]> {
        (0..self.len()).map(|index| self.get(index).unwrap_or_default())
    }

    pub(crate) fn extend_last(&mut self, points: impl IntoIterator<Item = Point>) {
        if self.starts.is_empty() {
            self.starts.push(0);
        }
        self.points.extend(points);
    }

    pub(crate) fn last_mut(&mut self) -> &mut [Point] {
        let start = self.starts.last().copied().unwrap_or(0);
        &mut self.points[start..]
    }
}

pub fn area(polygon: &[Point]) -> f64 {
    let Some((first, last)) = polygon.first().zip(polygon.last()) else { return 0.0 };
    let sum = polygon.windows(2).fold(0.0, |sum, pair| sum + pair[0][0] * pair[1][1] - pair[1][0] * pair[0][1]);
    sum + last[0] * first[1] - first[0] * last[1]
}

#[derive(Clone, Copy, Debug)]
pub struct Bend {
    corners: [Point; 4],
    parts: u16,
}

impl Bend {
    pub fn new(start: Point, first: Point, second: Point, end: Point, tolerance: f64) -> Self {
        let turn = |a: Point, b: Point, c: Point| length([a[0] - 2.0 * b[0] + c[0], a[1] - 2.0 * b[1] + c[1]]);
        let depth = most(turn(start, first, second), turn(first, second, end));
        let parts = if depth.is_finite() {
            most(1.0, least(400.0, (0.75 * depth / tolerance).sqrt().ceil())) as u16
        } else {
            1
        };
        Self { corners: [start, first, second, end], parts }
    }

    pub fn parts(&self) -> usize {
        usize::from(self.parts)
    }

    fn inner(&self) -> impl ExactSizeIterator<Item = Point> {
        let [start, first, second, end] = self.corners;
        let count = f64::from(self.parts);
        (1..self.parts).map(move |part| {
            let t = f64::from(part) / count;
            let u = 1.0 - t;
            let shares = [u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t];
            [0, 1].map(|axis| {
                start[axis] * shares[0] + first[axis] * shares[1] + second[axis] * shares[2] + end[axis] * shares[3]
            })
        })
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Line<'a> {
    pub points: &'a [Point],
    pub inside_curve: &'a [bool],
    pub is_closed: bool,
}

#[derive(Clone, Debug, Default)]
pub struct Lines {
    contours: Contours,
    inside_curve: Vec<bool>,
    closed: Vec<bool>,
}

impl Lines {
    pub const fn new() -> Self {
        Self { contours: Contours::new(), inside_curve: Vec::new(), closed: Vec::new() }
    }

    pub fn clear(&mut self) {
        self.contours.clear();
        self.inside_curve.clear();
        self.closed.clear();
    }

    pub fn is_empty(&self) -> bool {
        self.contours.is_empty()
    }

    pub fn len(&self) -> usize {
        self.contours.len()
    }

    pub fn start(&mut self, point: Point) {
        self.contours.push([point]);
        self.inside_curve.push(false);
        self.closed.push(false);
    }

    pub fn line(&mut self, end: Point, is_inside_curve: bool) {
        if self.is_empty() {
            return self.start(end);
        }
        self.contours.extend_last([end]);
        self.inside_curve.push(is_inside_curve);
    }

    pub fn curve(&mut self, bend: &Bend) {
        if self.is_empty() {
            self.start(bend.corners[0]);
        }
        self.contours.extend_last(bend.inner());
        self.contours.extend_last([bend.corners[3]]);
        self.inside_curve.extend(repeat_n(true, bend.parts() - 1));
        self.inside_curve.push(false);
    }

    pub fn close(&mut self) {
        if let Some(last) = self.closed.last_mut() {
            *last = true;
        }
    }

    pub fn end(&self) -> Option<Point> {
        self.contours.points().last().copied()
    }

    pub fn contours(&self) -> &Contours {
        &self.contours
    }

    pub fn into_contours(self) -> Contours {
        self.contours
    }

    pub fn iter(&self) -> impl ExactSizeIterator<Item = Line<'_>> {
        (0..self.len()).map(|index| {
            let points = self.contours.get(index).unwrap_or_default();
            let start = self.contours.starts[index];
            Line {
                points,
                inside_curve: &self.inside_curve[start..start + points.len()],
                is_closed: self.closed[index],
            }
        })
    }
}
