use super::words::Name;
use crate::bounds::Bounds;
use crate::number::{Reach, pixels, starts_number};
use crate::scan::byte;
use path_raster::Point;

#[derive(Clone, Copy)]
pub(super) struct Rect {
    pub low: Point,
    pub high: Point,
}

impl Rect {
    pub const EMPTY: Self = Self { low: [0.0; 2], high: [0.0; 2] };

    pub fn size(self) -> Point {
        [self.high[0] - self.low[0], self.high[1] - self.low[1]]
    }

    pub fn corners(self) -> [Point; 4] {
        let ([x, y], [right, bottom]) = (self.low, self.high);
        [self.low, [right, y], self.high, [x, bottom]]
    }

    pub fn is_empty(self) -> bool {
        !(self.high[0] > self.low[0] && self.high[1] > self.low[1])
    }
}

impl From<Bounds> for Rect {
    fn from(bounds: Bounds) -> Self {
        Self { low: [bounds.left, bounds.top].map(f64::from), high: [bounds.right, bounds.bottom].map(f64::from) }
    }
}

pub(super) struct Units {
    pub is_box: bool,
    pub bounds: Rect,
    pub view: [f32; 2],
    pub font_size: f32,
}

impl Units {
    pub fn rect<'a>(&self, standard: Rect, value: impl Fn(Name) -> Option<&'a [u8]>) -> Rect {
        let size = self.bounds.size();
        let part = |name, axis: usize| {
            let text = value(name).filter(|text| starts_number(byte(text, 0)))?;
            let reach = Reach::of(if self.is_box { 1.0 } else { self.view[axis] });
            let length = f64::from(pixels(text, self.font_size, reach));
            length.is_finite().then(|| if self.is_box { length * size[axis] } else { length })
        };
        let origin = if self.is_box { self.bounds.low } else { [0.0; 2] };
        let low = [0, 1].map(|axis| {
            part([Name::X, Name::Y][axis], axis).map_or(standard.low[axis], |length| origin[axis] + length)
        });
        let size = standard.size();
        let high = [0, 1].map(|axis| low[axis] + part([Name::Width, Name::Height][axis], axis).unwrap_or(size[axis]));
        Rect { low, high }
    }
}
