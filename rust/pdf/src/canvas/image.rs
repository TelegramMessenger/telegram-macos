use super::{Brush, blend::put};
use crate::{
    budget::Budget,
    color::Color,
    function::bounded,
    matrix::Matrix,
    picture::{Picture, Veil},
};

pub(crate) struct PictureBrush<'a> {
    picture: &'a Picture,
    back: Matrix,
}

impl<'a> PictureBrush<'a> {
    pub fn new(picture: &'a Picture, back: Matrix) -> Self {
        Self { picture, back }
    }
}

impl Brush for PictureBrush<'_> {
    fn row(&self, x: usize, y: usize, out: &mut [Color], _: &mut Budget<'_>) {
        let y = y as f64 + 0.5;
        for (x, color) in (x..).zip(out) {
            let [u, v] = self.back.apply([x as f64 + 0.5, y]);
            *color = self.picture.color(u, 1.0 - v);
        }
    }

    fn opaque_row(&self, x: usize, y: usize, out: &mut [[u8; 4]]) -> bool {
        let [a, b, c, d, dx, dy] = self.back.0;
        if self.picture.has_alpha() || b != 0.0 || c != 0.0 {
            return false;
        }
        let (w, h) = (self.picture.width(), self.picture.height());
        let source = self.picture.pixels().as_chunks::<4>().0;
        let v = (1.0 - (d * (y as f64 + 0.5) + dy)) * h as f64;
        if !self.picture.is_smooth() {
            let row = (v as usize).min(h - 1) * w;
            let source = &source[row..row + w];
            for (x, pixel) in (x..).zip(out) {
                let u = (a * (x as f64 + 0.5) + dx) * w as f64;
                composite(pixel, source[(u as usize).min(w - 1)]);
            }
            return true;
        }
        let v = (v - 0.5).min((h - 1) as f64).max(0.0);
        let top = v as usize;
        let bottom = (top + 1).min(h - 1);
        let down = (v - top as f64) as f32;
        let first = &source[top * w..(top + 1) * w];
        let second = &source[bottom * w..(bottom + 1) * w];
        for (x, pixel) in (x..).zip(out) {
            let u = (a * (x as f64 + 0.5) + dx) * w as f64;
            let u = (u - 0.5).min((w - 1) as f64).max(0.0);
            let left = u as usize;
            let right = (left + 1).min(w - 1);
            let across = (u - left as f64) as f32;
            if across == 0.0 && down == 0.0 {
                composite(pixel, first[left]);
                continue;
            }
            let upper = interpolate(first[left], first[right], across);
            let lower = interpolate(second[left], second[right], across);
            let color: Color = std::array::from_fn(|i| upper[i] * (1.0 - down) + lower[i] * down);
            if color[3] == 1.0 {
                *pixel = color.map(|v| (v * 255.0 + 0.5) as u8);
            } else if color[3] > 0.0 {
                put(pixel, color, color[3]);
            }
        }
        true
    }
}

#[inline]
fn composite(pixel: &mut [u8; 4], sample: [u8; 4]) {
    match sample[3] {
        0 => {}
        255 => *pixel = sample,
        _ => {
            let color = sample.map(|v| f32::from(v) / 255.0);
            put(pixel, color, color[3]);
        }
    }
}

#[inline]
fn interpolate(left: [u8; 4], right: [u8; 4], share: f32) -> Color {
    std::array::from_fn(|i| f32::from(left[i]) / 255.0 * (1.0 - share) + f32::from(right[i]) / 255.0 * share)
}

pub(crate) struct Stencil<'a, B> {
    brush: &'a B,
    veil: &'a Veil,
    back: Matrix,
}

impl<'a, B: Brush> Stencil<'a, B> {
    pub fn new(brush: &'a B, veil: &'a Veil, back: Matrix) -> Self {
        Self { brush, veil, back }
    }
}

impl<B: Brush> Brush for Stencil<'_, B> {
    fn row(&self, x: usize, y: usize, out: &mut [Color], budget: &mut Budget<'_>) {
        self.brush.row(x, y, out, budget);
        let width = self.veil.width();
        let height = self.veil.height();
        let shares = self.veil.values();
        for (x, color) in (x..).zip(out) {
            let [u, v] = self.back.apply([x as f64 + 0.5, y as f64 + 0.5]);
            let column = (bounded(u, 0.0, 0.999999) * width as f64) as usize;
            let row = (bounded(1.0 - v, 0.0, 0.999999) * height as f64) as usize;
            color[3] *= 1.0 - shares[row * width + column];
        }
    }
}
