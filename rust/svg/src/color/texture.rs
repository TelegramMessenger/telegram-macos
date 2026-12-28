use super::affine::Affine;
use super::budget::{Budget, Hold};
use super::film::allows_pixels;
use super::pixels::{Color, share};
use path_raster::Point;
use std::ops::Range;
use std::rc::Rc;

pub(super) struct TexturePixels {
    pub size: [usize; 2],
    pub bytes: Vec<u8>,
    pub _hold: Hold,
}

impl TexturePixels {
    pub fn half(&self, budget: &mut Budget) -> Option<Self> {
        let [width, height] = self.size;
        let [small_width, small_height] = self.size.map(|side| (side / 2).max(1));
        let count = small_width * small_height;
        if !allows_pixels(budget, width * height) || !allows_pixels(budget, count) {
            return None;
        }
        let hold = budget.hold(count * 4)?;
        let mut bytes = Vec::with_capacity(count * 4);
        let pixels = self.bytes.as_chunks::<4>().0;
        let across = weights(width);
        let down = weights(height);
        for y in 0..small_height {
            for x in 0..small_width {
                let mut sum = [8_u32; 4];
                for (j, &high) in down.iter().enumerate() {
                    let start = (2 * y + j) * width + 2 * x;
                    for (i, &wide) in across.iter().enumerate() {
                        let sample = pixels[start + i];
                        let weight = high * wide;
                        for (total, value) in sum.iter_mut().zip(sample) {
                            *total += u32::from(value) * weight;
                        }
                    }
                }
                bytes.extend(sum.map(|value| (value >> 4) as u8));
            }
        }
        Some(Self { size: [small_width, small_height], bytes, _hold: hold })
    }
}

fn weights(side: usize) -> &'static [u32] {
    if side == 1 {
        &[4]
    } else if side.is_multiple_of(2) {
        &[2, 2]
    } else {
        &[1, 2, 1]
    }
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
    pub fn new(
        pixels: Rc<TexturePixels>,
        matrix: Affine,
        opacity: f32,
        repeats: bool,
        is_smooth: bool,
    ) -> Option<Self> {
        let Affine { across, down, origin } = matrix.inverse()?;
        let start = [0, 1].map(|axis| origin[axis] + (across[axis] + down[axis]) / 2.0);
        let smooth = is_smooth
            && (across != [1.0, 0.0] || down != [0.0, 1.0] || start.iter().any(|&value| value != value.floor() + 0.5));
        let origin = if smooth { start.map(|value| value - 0.5) } else { start };
        Some(Self { pixels, origin, across, down, opacity, smooth, repeats })
    }

    pub fn cost(&self) -> usize {
        if self.smooth { 12 } else { 4 }
    }

    fn wrap(&self, value: i64, side: usize) -> usize {
        if value >= 0 && value < side as i64 {
            value as usize
        } else if self.repeats {
            value.rem_euclid(side as i64) as usize
        } else {
            value.clamp(0, side as i64 - 1) as usize
        }
    }

    fn after(&self, value: i64, wrapped: usize, side: usize) -> usize {
        if !self.repeats {
            self.wrap(value + 1, side)
        } else if wrapped + 1 == side {
            0
        } else {
            wrapped + 1
        }
    }

    fn line(&self, row: usize) -> &[[u8; 4]] {
        let width = self.pixels.size[0];
        self.pixels.bytes[row * width * 4..][..width * 4].as_chunks().0
    }

    fn pixel(&self, x: i64, y: i64) -> Color {
        let [width, height] = self.pixels.size;
        let offset = (self.wrap(y, height) * width + self.wrap(x, width)) * 4;
        [0, 1, 2, 3].map(|lane| share(self.pixels.bytes[offset + lane]))
    }

    pub fn colors(&self, columns: Range<usize>, row: usize, colors: &mut Vec<Color>) {
        let [width, height] = self.pixels.size;
        let place = |axis: usize, column: usize| {
            self.origin[axis] + self.across[axis] * column as f64 + self.down[axis] * row as f64
        };
        let y = place(1, columns.start);
        if self.across[1] != 0.0 || y.is_nan() || y.abs() >= 1e15 {
            colors.extend(columns.map(|column| self.color(column, row)));
            return;
        }
        if !self.smooth {
            self.unblended(columns, y.floor() as i64, row, colors);
            return;
        }
        let top = y.floor();
        let fy = (y - top) as f32;
        let line = |y: i64| self.pixels.bytes[self.wrap(y, height) * width * 4..][..width * 4].as_chunks::<4>().0;
        let (upper, lower) = (line(top as i64), line(top as i64 + 1));
        let mut cell = None;
        let mut corners = [[0.0; 4]; 4];
        colors.extend(columns.map(|column| {
            let x = place(0, column);
            if x.is_nan() || x.abs() >= 1e15 {
                return [0.0; 4];
            }
            let left = x.floor();
            if cell != Some(left as i64) {
                cell = Some(left as i64);
                let [first, second] = [0, 1].map(|step| self.wrap(left as i64 + step, width));
                corners = [upper[first], upper[second], lower[first], lower[second]].map(|pixel| pixel.map(share));
            }
            let [upper_left, upper_right, lower_left, lower_right] = corners;
            let fx = (x - left) as f32;
            [0, 1, 2, 3].map(|lane| {
                let upper = upper_left[lane] * (1.0 - fx) + upper_right[lane] * fx;
                let lower = lower_left[lane] * (1.0 - fx) + lower_right[lane] * fx;
                (upper * (1.0 - fy) + lower * fy) * self.opacity
            })
        }));
    }

    fn unblended(&self, columns: Range<usize>, y: i64, row: usize, colors: &mut Vec<Color>) {
        colors.extend(columns.map(|column| {
            let x = self.origin[0] + self.across[0] * column as f64 + self.down[0] * row as f64;
            if x.is_nan() || x.abs() >= 1e15 {
                [0.0; 4]
            } else {
                self.pixel(x.floor() as i64, y).map(|value| value * self.opacity)
            }
        }));
    }

    pub fn color(&self, column: usize, row: usize) -> Color {
        let point =
            [0, 1].map(|axis| self.origin[axis] + self.across[axis] * column as f64 + self.down[axis] * row as f64);
        if !point.iter().all(|value| value.abs() < 1e15) {
            return [0.0; 4];
        }
        let [left, top] = point.map(f64::floor);
        let [width, height] = self.pixels.size;
        let (x, y) = (self.wrap(left as i64, width), self.wrap(top as i64, height));
        let upper = self.line(y);
        let upper_left = upper[x].map(share);
        if !self.smooth {
            return upper_left.map(|value| value * self.opacity);
        }
        let (fx, fy) = ((point[0] - left) as f32, (point[1] - top) as f32);
        let right = self.after(left as i64, x, width);
        let lower = self.line(self.after(top as i64, y, height));
        let (upper_right, lower_left, lower_right) =
            (upper[right].map(share), lower[x].map(share), lower[right].map(share));
        [0, 1, 2, 3].map(|lane| {
            let upper = upper_left[lane] * (1.0 - fx) + upper_right[lane] * fx;
            let lower = lower_left[lane] * (1.0 - fx) + lower_right[lane] * fx;
            (upper * (1.0 - fy) + lower * fy) * self.opacity
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::color::budget::{Budget, Limits};

    #[test]
    fn a_row_has_the_colours_of_its_pixels() {
        let size = [7, 5];
        let bytes: Vec<u8> = (0..size[0] * size[1] * 4).map(|index| (index * 73 % 251) as u8).collect();
        let _hold = Budget::new(Limits::PICTURE).hold(bytes.len()).unwrap();
        let pixels = Rc::new(TexturePixels { size, bytes, _hold });
        let matrices = [
            ([1.0, 0.0], [0.0, 1.0], [0.0, 0.0]),
            ([0.37, 0.0], [0.0, 2.3], [-41.7, 3.2]),
            ([-1.9, 0.0], [0.4, 0.8], [12.5, -9.0]),
            ([0.7, 0.7], [-0.7, 0.7], [0.0, 0.0]),
            ([3e13, 0.0], [0.0, 1.0], [0.0, 2e15]),
        ];
        for ((across, down, origin), repeats) in
            matrices.into_iter().flat_map(|matrix| [(matrix, true), (matrix, false)])
        {
            let texture = Texture::new(pixels.clone(), Affine { across, down, origin }, 0.6, repeats, true).unwrap();
            for row in 0..20 {
                let mut colors = Vec::new();
                texture.colors(3..90, row, &mut colors);
                let expected: Vec<Color> = (3..90).map(|column| texture.color(column, row)).collect();
                assert_eq!(colors, expected);
            }
        }
    }
}
