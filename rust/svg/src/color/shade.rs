use super::affine::Affine;
use super::pattern::Pattern;
use super::pixels::Color;
use super::tint::Tint;
use crate::number::{larger, smaller};
use path_raster::Point;
use std::ops::Range;
use std::rc::Rc;

const TINY: f64 = 1e-12;

pub enum Shade {
    Solid(Color),
    Ramp(Ramp),
    Pattern(Pattern),
}

pub fn premultiplied(tint: Tint, opacity: f32) -> Color {
    let alpha = tint[3] * opacity;
    [tint[0] * alpha, tint[1] * alpha, tint[2] * alpha, alpha]
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Stop {
    pub offset: f64,
    pub tint: Tint,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Spread {
    Pad,
    Reflect,
    Repeat,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Form {
    Linear { from: Point, to: Point },
    Radial { center: Point, radius: f64, focus: Point, focus_radius: f64 },
}

pub struct Ramp {
    stops: Rc<[Stop]>,
    spread: Spread,
    opacity: f32,
    origin: Point,
    across: Point,
    down: Point,
    start: Point,
    way: Point,
    square: f64,
    circle: Option<Circle>,
}

#[derive(Clone, Copy)]
struct Circle {
    radius: f64,
    growth: f64,
}

fn dot(a: Point, b: Point) -> f64 {
    a[0] * b[0] + a[1] * b[1]
}

fn step(from: Point, to: Point) -> Point {
    [to[0] - from[0], to[1] - from[1]]
}

impl Ramp {
    pub fn new(form: Form, stops: Rc<[Stop]>, spread: Spread, opacity: f32, matrix: &Affine) -> Option<Self> {
        let Affine { across, down, origin } = matrix.inverse()?;
        let origin = [0, 1].map(|axis| origin[axis] + (across[axis] + down[axis]) / 2.0);
        let (start, way, circle) = match form {
            Form::Linear { from, to } => (from, step(from, to), None),
            Form::Radial { center, radius, focus, focus_radius } => {
                (focus, step(focus, center), Some(Circle { radius: focus_radius, growth: radius - focus_radius }))
            }
        };
        let square = dot(way, way) - circle.map_or(0.0, |circle| circle.growth * circle.growth);
        let is_drawn = square.is_finite() && (circle.is_some() || square > 0.0);
        is_drawn.then_some(Self { stops, spread, opacity, origin, across, down, start, way, square, circle })
    }

    fn constant_along(&self, delta: Point) -> bool {
        self.circle.is_none()
            && (0..2).all(|axis| {
                delta[axis] == 0.0
                    || self.way[axis] == 0.0
                        && (self.origin[axis].abs()
                            + self.start[axis].abs()
                            + (self.across[axis].abs() + self.down[axis].abs()) * super::canvas::LONGEST_SIDE)
                            .is_finite()
            })
    }

    fn color(&self, column: usize, row: usize, next: &mut usize) -> Color {
        let point = [0, 1].map(|axis| {
            self.origin[axis] + self.across[axis] * column as f64 + self.down[axis] * row as f64 - self.start[axis]
        });
        let place = match self.circle {
            None => dot(point, self.way) / self.square,
            Some(circle) => self.ring(point, circle),
        };
        if !place.is_finite() {
            return [0.0; 4];
        }
        let place = match self.spread {
            Spread::Pad => place,
            Spread::Repeat => place - place.floor(),
            Spread::Reflect => {
                let place = place.abs() % 2.0;
                if place > 1.0 { 2.0 - place } else { place }
            }
        };
        premultiplied(self.tint(place, next), self.opacity)
    }

    fn tint(&self, place: f64, next: &mut usize) -> Tint {
        if (*next > 0 && self.stops[*next - 1].offset > place)
            || (*next < self.stops.len() && self.stops[*next].offset <= place)
        {
            *next = self.stops.partition_point(|stop| stop.offset <= place);
        }
        let next = *next;
        let after = &self.stops[next.min(self.stops.len() - 1)];
        let before = &self.stops[next.saturating_sub(1)];
        let width = after.offset - before.offset;
        if width > 0.0 {
            let share = ((place - before.offset) / width) as f32;
            [0, 1, 2, 3].map(|lane| before.tint[lane] + (after.tint[lane] - before.tint[lane]) * share)
        } else {
            before.tint
        }
    }

    fn ring(&self, point: Point, Circle { radius, growth }: Circle) -> f64 {
        if self.way == [0.0; 2] && radius == 0.0 && growth > 0.0 && self.square <= -TINY {
            return (-self.square * dot(point, point)).sqrt() / -self.square;
        }
        let half = dot(point, self.way) + radius * growth;
        let rest = dot(point, point) - radius * radius;
        let fits = |place: f64| radius + place * growth >= 0.0;
        if self.square.abs() < TINY {
            let place = rest / (2.0 * half);
            return if half != 0.0 && fits(place) { place } else { f64::NAN };
        }
        let root = half * half - self.square * rest;
        if root.is_nan() || root < 0.0 {
            return f64::NAN;
        }
        let first = (half + root.sqrt()) / self.square;
        let second = (half - root.sqrt()) / self.square;
        let places = [larger(first, second), smaller(first, second)];
        places.into_iter().find(|&place| fits(place)).unwrap_or(f64::NAN)
    }
}

impl Shade {
    pub fn solid(tint: Tint, opacity: f32) -> Self {
        Self::Solid(premultiplied(tint, opacity))
    }

    pub fn is_visible(&self) -> bool {
        !matches!(self, Self::Solid(color) if color[3] <= 0.0)
    }

    pub fn cost(&self) -> usize {
        match self {
            Self::Solid(_) => 1,
            Self::Ramp(_) => 4,
            Self::Pattern(pattern) => pattern.cost(),
        }
    }

    pub fn same_on_each_row(&self) -> bool {
        matches!(self, Self::Ramp(ramp) if ramp.constant_along(ramp.down))
    }

    pub fn colors<'a>(&self, columns: Range<usize>, row: usize, colors: &'a mut Vec<Color>) -> &'a [Color] {
        colors.clear();
        match self {
            Self::Solid(color) => colors.resize(columns.len(), *color),
            Self::Ramp(ramp) => {
                let mut next = 0;
                if ramp.constant_along(ramp.across) {
                    colors.resize(columns.len(), ramp.color(columns.start, row, &mut next));
                } else {
                    colors.extend(columns.map(|column| ramp.color(column, row, &mut next)));
                }
            }
            Self::Pattern(pattern) => colors.extend(columns.map(|column| pattern.color(column, row))),
        }
        colors
    }
}
