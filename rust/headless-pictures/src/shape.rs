use telegram_picture_filters::{Ink, Rect};

use crate::geometry::{is_empty, is_unbounded, least, most};
use crate::space::{CLEAR, mix, times};

#[derive(Clone, Copy, Debug)]
pub enum Fraction {
    Linear { start: (f64, f64), direction: (f64, f64), length: f64 },
    Radial { center: (f64, f64), radii: (f64, f64) },
}

impl Fraction {
    pub fn linear(start: (f64, f64), end: (f64, f64)) -> Option<Self> {
        let (x, y) = (end.0 - start.0, end.1 - start.1);
        let length = x.hypot(y);
        if !(length.is_finite() && length > 0.0) {
            return None;
        }
        Some(Self::Linear { start, direction: (x / length, y / length), length })
    }

    pub fn radial(center: (f64, f64), radii: (f64, f64)) -> Option<Self> {
        let fits = center.0.is_finite() && center.1.is_finite() && radii.1.is_finite();
        (fits && radii.0 >= 0.0 && radii.1 > radii.0).then_some(Self::Radial { center, radii })
    }

    #[inline(always)]
    fn at(&self, x: f64, y: f64) -> f64 {
        match *self {
            Self::Linear { start, direction, length } => {
                ((x - start.0) * direction.0 + (y - start.1) * direction.1) / length
            }
            Self::Radial { center, radii } => ((x - center.0).hypot(y - center.1) - radii.0) / (radii.1 - radii.0),
        }
    }

    #[inline(always)]
    pub fn ink(&self, colors: &[Ink; 2], x: f64, y: f64) -> Ink {
        mix(colors[0], colors[1], least(1.0, most(0.0, self.at(x, y))) as f32)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct RoundedRect {
    area: Rect,
    ink: Ink,
    radius: f64,
    straight: (f64, f64),
}

impl RoundedRect {
    pub fn new(area: Rect, radius: f64, ink: Ink) -> Option<Self> {
        let area = area.normalized();
        if is_empty(area) || is_unbounded(area) || !radius.is_finite() || !(radius >= 0.0) {
            return None;
        }
        let radius = least(radius, least(area.width, area.height) / 2.0);
        Some(Self { area, ink, radius, straight: (area.width / 2.0 - radius, area.height / 2.0 - radius) })
    }

    #[inline(always)]
    pub fn ink(&self, x: f64, y: f64) -> Ink {
        if !self.area.covers(x, y) {
            return CLEAR;
        }
        let across = (x - (self.area.x + self.area.width * 0.5)).abs() - self.straight.0;
        let down = (y - (self.area.y + self.area.height * 0.5)).abs() - self.straight.1;
        if (across <= 0.0 || down <= 0.0) && most(across, down) <= self.radius - 0.5 {
            return self.ink;
        }
        let outside = most(across, 0.0).hypot(most(down, 0.0));
        let distance = outside + least(most(across, down), 0.0) - self.radius;
        times(self.ink, least(1.0, most(0.0, 0.5 - distance)) as f32)
    }
}
