use super::{Brush, blend::put};
use crate::{
    budget::Budget,
    color::Color,
    function::bounded,
    matrix::Matrix,
    picture::{Picture, Veil},
};
use std::ops::Range;

#[derive(Clone, Copy)]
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

    fn straight(&self, columns: Range<usize>) -> Option<Straight<'_>> {
        Straight::new(self, columns)
    }

    fn apart(&self) -> Option<Box<dyn Brush + Sync + '_>> {
        Some(Box::new(*self))
    }
}

struct Column {
    left: usize,
    right: usize,
    across: f32,
}

pub(crate) struct Straight<'a> {
    picture: &'a Picture,
    rows: [f64; 2],
    first: usize,
    columns: Vec<Column>,
}

#[derive(Default)]
pub(super) struct Kept {
    rows: [Option<usize>; 2],
    colors: [Vec<Color>; 2],
}

impl Kept {
    pub fn forget(&mut self) {
        self.rows = [None; 2];
    }
}

impl<'a> Straight<'a> {
    pub fn new(brush: &PictureBrush<'a>, columns: Range<usize>) -> Option<Self> {
        let [a, b, c, d, dx, dy] = brush.back.0;
        let picture = brush.picture;
        if picture.has_alpha() || b != 0.0 || c != 0.0 {
            return None;
        }
        let width = picture.width();
        let first = columns.start;
        let column = |x| {
            let u = (a * (x as f64 + 0.5) + dx) * width as f64;
            if !picture.is_smooth() {
                return Column { left: (u as usize).min(width - 1), right: 0, across: 0.0 };
            }
            let u = (u - 0.5).min((width - 1) as f64).max(0.0);
            let left = u as usize;
            Column { left, right: (left + 1).min(width - 1), across: (u - left as f64) as f32 }
        };
        Some(Self { picture, rows: [d, dy], first, columns: columns.map(column).collect() })
    }

    pub(super) fn paint(&self, x: usize, y: usize, out: &mut [[u8; 4]], kept: &mut Kept) {
        let (width, height) = (self.picture.width(), self.picture.height());
        let source = |row: usize| &self.picture.pixels().as_chunks::<4>().0[row * width..(row + 1) * width];
        let v = (1.0 - (self.rows[0] * (y as f64 + 0.5) + self.rows[1])) * height as f64;
        let part = x - self.first..x - self.first + out.len();
        if !self.picture.is_smooth() {
            let row = source((v as usize).min(height - 1));
            for (pixel, column) in out.iter_mut().zip(&self.columns[part]) {
                let color = row[column.left];
                if color[3] == 255 {
                    *pixel = color;
                } else {
                    let color = color.map(|v| f32::from(v) / 255.0);
                    put(pixel, color, color[3]);
                }
            }
            return;
        }
        let v = (v - 0.5).min((height - 1) as f64).max(0.0);
        let top = v as usize;
        let down = (v - top as f64) as f32;
        if kept.rows[0] != Some(top) {
            kept.rows.swap(0, 1);
            kept.colors.swap(0, 1);
        }
        for (i, row) in [top, (top + 1).min(height - 1)].into_iter().enumerate() {
            if kept.rows[i] != Some(row) {
                kept.rows[i] = Some(row);
                self.interpolate(source(row), &mut kept.colors[i]);
            }
        }
        let [upper, lower] = &kept.colors;
        for ((pixel, upper), lower) in out.iter_mut().zip(&upper[part.clone()]).zip(&lower[part]) {
            let color: Color = std::array::from_fn(|i| upper[i] * (1.0 - down) + lower[i] * down);
            put(pixel, color, color[3]);
        }
    }

    fn interpolate(&self, row: &[[u8; 4]], colors: &mut Vec<Color>) {
        colors.resize(self.columns.len(), [0.0; 4]);
        for (color, column) in colors.iter_mut().zip(&self.columns) {
            let (left, right) = (row[column.left], row[column.right]);
            *color = std::array::from_fn(|i| {
                f32::from(left[i]) / 255.0 * (1.0 - column.across) + f32::from(right[i]) / 255.0 * column.across
            });
        }
    }
}

pub(crate) struct Stencil<'a, B> {
    brush: B,
    veil: &'a Veil,
    back: Matrix,
}

impl<'a, B: Brush> Stencil<'a, B> {
    pub fn new(brush: B, veil: &'a Veil, back: Matrix) -> Self {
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

    fn apart(&self) -> Option<Box<dyn Brush + Sync + '_>> {
        let &Self { veil, back, .. } = self;
        Some(Box::new(Stencil { brush: self.brush.solid()?, veil, back }))
    }
}
