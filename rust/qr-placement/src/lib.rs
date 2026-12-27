#![forbid(unsafe_code)]

mod drift;
mod pointer;

pub use drift::{Drift, Sample};
pub use pointer::{Drag, Pan, Tilt};

pub type Pair = [f64; 2];

pub const CARD_WIDTH: f64 = 300.0;
pub const CORNER_RADIUS: f64 = 40.0;
pub const CODE_SIDE: f64 = 200.0;
pub const CODE_ORIGIN: Pair = [(CARD_WIDTH - CODE_SIDE) * 0.5, 50.0];
pub const PILL_RESERVE: f64 = 40.0;
pub const GROUP_SHIFT: f64 = -9.5;

pub fn card_size(username: bool) -> Pair {
    [CARD_WIDTH, if username { 319.0 } else { 300.0 }]
}

pub fn card_center([w, h]: Pair, username: bool) -> Pair {
    let height = card_size(username)[1];
    [w * 0.5, h / 2.0 + GROUP_SHIFT - (height + PILL_RESERVE) / 2.0 + height / 2.0]
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub origin: Pair,
    pub size: Pair,
}

impl Rect {
    pub fn screen(screen: Pair, size: Pair, username: bool) -> Self {
        let center = card_center(screen, username);
        Self { origin: std::array::from_fn(|i| center[i] - size[i] * 0.5), size }
    }

    pub fn fitted(canvas: Pair, size: Pair) -> Self {
        let mut scale = 1.0;
        for ratio in [canvas[0] * 0.74 / size[0], canvas[1] * 0.62 / size[1]] {
            if ratio < scale {
                scale = ratio;
            }
        }
        let size = size.map(|v| v * scale);
        Self { origin: std::array::from_fn(|i| (canvas[i] - size[i]) * 0.5), size }
    }

    pub fn export(&self, canvas: Pair, size: Pair, screen: Pair) -> Self {
        if (canvas[0] - screen[0]).abs() < 0.5 && (canvas[1] - screen[1]).abs() < 0.5 {
            *self
        } else {
            Self::fitted(canvas, size)
        }
    }

    pub fn map(&self, point: Pair, screen: &Self) -> Pair {
        let scale = self.size[0].abs() / screen.size[0].abs().max(1.0);
        let mid = |r: &Self, i: usize| {
            let x = r.origin[i];
            let w = r.size[i];
            if cfg!(target_vendor = "apple") {
                x + w.min(0.0) + w.abs() * 0.5
            } else {
                (x + w.min(0.0) + (x + w.max(0.0))) * 0.5
            }
        };
        std::array::from_fn(|i| mid(self, i) + (point[i] - mid(screen, i)) * scale)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Canvas {
    pub size: Pair,
    pub scale: f64,
}

impl Canvas {
    pub const STORY: Self = Self { size: [360.0, 640.0], scale: 3.0 };
    pub fn pixels(&self) -> Pair {
        self.size.map(|v| (v * self.scale).round())
    }
}
