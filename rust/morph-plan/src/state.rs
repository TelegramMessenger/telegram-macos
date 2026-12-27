use crate::{larger, smaller};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct State {
    pub center_x: f64,
    pub center_y: f64,
    pub width: f64,
    pub height: f64,
    pub roundness: f64,
    pub openness: f64,
}

impl State {
    pub fn from_rect(rect: Rect, corner_radius: f64, openness: f64) -> Self {
        let half = smaller(rect.width, rect.height) / 2.0;
        let roundness = if half > 0.0 { larger(0.0, smaller(1.0, corner_radius / half)) } else { 0.0 };
        let (center_x, center_y) = (rect.x + rect.width / 2.0, rect.y + rect.height / 2.0);
        Self { center_x, center_y, width: rect.width, height: rect.height, roundness, openness }
    }

    pub fn from_values([center_x, center_y, width, height, roundness, openness]: [f64; 6]) -> Self {
        Self { center_x, center_y, width, height, roundness, openness }
    }

    pub fn values(&self) -> [f64; 6] {
        [self.center_x, self.center_y, self.width, self.height, self.roundness, self.openness]
    }

    pub fn rect(&self) -> Rect {
        Rect {
            x: self.center_x - self.width / 2.0,
            y: self.center_y - self.height / 2.0,
            width: self.width,
            height: self.height,
        }
    }

    pub fn corner_radius(&self) -> f64 {
        larger(0.0, smaller(1.0, self.roundness)) * smaller(self.width, self.height) / 2.0
    }
}
