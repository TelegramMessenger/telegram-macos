use super::affine::Affine;
use super::budget::Hold;
use super::pixels::{Color, share};
use path_raster::Point;
use std::rc::Rc;

pub(super) struct TexturePixels {
    pub size: [usize; 2],
    pub bytes: Vec<u8>,
    pub _hold: Hold,
}

pub(super) struct Texture {
    pixels: Rc<TexturePixels>,
    origin: Point,
    across: Point,
    down: Point,
    opacity: f32,
    smooth: bool,
    repeats: bool,
}

impl Texture {
    pub fn new(pixels: Rc<TexturePixels>, matrix: Affine, opacity: f32, repeats: bool) -> Option<Self> {
        let Affine { across, down, origin } = matrix.inverse()?;
        let start = [0, 1].map(|axis| origin[axis] + (across[axis] + down[axis]) / 2.0);
        let smooth =
            across != [1.0, 0.0] || down != [0.0, 1.0] || start.iter().any(|&value| value != value.floor() + 0.5);
        let origin = if smooth { start.map(|value| value - 0.5) } else { start };
        Some(Self { pixels, origin, across, down, opacity, smooth, repeats })
    }

    pub fn cost(&self) -> usize {
        if self.smooth { 12 } else { 4 }
    }

    fn pixel(&self, x: i64, y: i64) -> Color {
        let [width, height] = self.pixels.size;
        let wrap = |value: i64, side: usize| {
            if value >= 0 && value < side as i64 {
                value as usize
            } else if self.repeats {
                value.rem_euclid(side as i64) as usize
            } else {
                value.clamp(0, side as i64 - 1) as usize
            }
        };
        let offset = (wrap(y, height) * width + wrap(x, width)) * 4;
        [0, 1, 2, 3].map(|lane| share(self.pixels.bytes[offset + lane]))
    }

    pub fn color(&self, column: usize, row: usize) -> Color {
        let point =
            [0, 1].map(|axis| self.origin[axis] + self.across[axis] * column as f64 + self.down[axis] * row as f64);
        if !point.iter().all(|value| value.abs() < 1e15) {
            return [0.0; 4];
        }
        let [left, top] = point.map(f64::floor);
        let (x, y) = (left as i64, top as i64);
        let upper_left = self.pixel(x, y);
        if !self.smooth {
            return upper_left.map(|value| value * self.opacity);
        }
        let (fx, fy) = ((point[0] - left) as f32, (point[1] - top) as f32);
        let (upper_right, lower_left, lower_right) =
            (self.pixel(x + 1, y), self.pixel(x, y + 1), self.pixel(x + 1, y + 1));
        [0, 1, 2, 3].map(|lane| {
            let upper = upper_left[lane] * (1.0 - fx) + upper_right[lane] * fx;
            let lower = lower_left[lane] * (1.0 - fx) + lower_right[lane] * fx;
            (upper * (1.0 - fy) + lower * fy) * self.opacity
        })
    }
}
