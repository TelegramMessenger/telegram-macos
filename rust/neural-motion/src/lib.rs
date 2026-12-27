#![forbid(unsafe_code)]

mod cloud;
mod math;
mod mosaic;
mod near;
mod raster;
mod threads;

pub use cloud::{ChatNeuralCloud, ChatNeuralFrame};
pub use mosaic::{NeuralMosaic, NeuralPixels};
pub use raster::{ChatNeuralMask, NeuralRaster, NeuralRasterOutput};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

impl Size {
    pub const ZERO: Self = Self { width: 0.0, height: 0.0 };

    #[inline(always)]
    pub const fn new(width: f64, height: f64) -> Self {
        Self { width, height }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub const ZERO: Self = Self { x: 0.0, y: 0.0, width: 0.0, height: 0.0 };

    #[inline(always)]
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self { x, y, width, height }
    }
}
