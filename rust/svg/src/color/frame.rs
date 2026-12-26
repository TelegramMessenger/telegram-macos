use super::tint::numbers;
use crate::matrix::Matrix;
use crate::number::{larger, smaller};
use crate::scan::contains;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    pub origin: [f32; 2],
    pub size: [f32; 2],
}

impl Frame {
    pub fn parse(text: &[u8]) -> Option<Self> {
        let mut values = numbers(text).map(|(value, _)| value as f32);
        let [x, y, width, height] = [values.next()?, values.next()?, values.next()?, values.next()?];
        let is_whole = values.next().is_none() && [x, y, width, height].iter().all(|value| value.is_finite());
        (is_whole && width > 0.0 && height > 0.0).then_some(Self { origin: [x, y], size: [width, height] })
    }

    pub fn matrix(&self, room: [f32; 2], aspect: &[u8]) -> Matrix {
        let mut scale = [room[0] / self.size[0], room[1] / self.size[1]];
        let mut gap = [0.0; 2];
        if !contains(aspect, b"none") {
            let choice = if contains(aspect, b"slice") { larger } else { smaller };
            scale = [choice(scale[0], scale[1]); 2];
            let part = |low: &[u8], high: &[u8]| {
                if contains(aspect, low) {
                    0.0
                } else if contains(aspect, high) {
                    1.0
                } else {
                    0.5
                }
            };
            gap[0] = (room[0] - self.size[0] * scale[0]) * part(b"xMin", b"xMax");
            gap[1] = (room[1] - self.size[1] * scale[1]) * part(b"YMin", b"YMax");
        }
        let [x, y] = [0, 1].map(|axis| gap[axis] - self.origin[axis] * scale[axis]);
        Matrix::new(scale[0], 0.0, 0.0, scale[1], x, y)
    }
}
