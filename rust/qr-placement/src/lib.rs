#![forbid(unsafe_code)]

mod drift;
mod export;
mod page;
mod pointer;

pub use drift::{Drift, Sample};
pub use export::{Export, Picture, Sprite};
pub use page::{Page, View};
pub use pointer::{Drag, Pan, Tilt};

pub type Pair = [f64; 2];

const CARD_WIDTH: f64 = 300.0;
const PILL_RESERVE: f64 = 40.0;
const GROUP_SHIFT: f64 = -9.5;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub origin: Pair,
    pub size: Pair,
}

pub fn card([width, height]: Pair, shows_username: bool) -> Rect {
    let size = [CARD_WIDTH, if shows_username { 319.0 } else { 300.0 }];
    let center = [width * 0.5, height / 2.0 + GROUP_SHIFT - (size[1] + PILL_RESERVE) / 2.0 + size[1] / 2.0];
    Rect { origin: std::array::from_fn(|i| center[i] - size[i] * 0.5), size }
}

impl Rect {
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

    pub fn export(&self, canvas: Pair, screen: Pair) -> Self {
        if (canvas[0] - screen[0]).abs() < 0.5 && (canvas[1] - screen[1]).abs() < 0.5 {
            *self
        } else {
            Self::fitted(canvas, self.size)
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
