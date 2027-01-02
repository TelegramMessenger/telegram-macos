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

const BYTE_SHARE: [f32; 256] = {
    let mut table = [0.0; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = i as f32 / 255.0;
        i += 1;
    }
    table
};

#[inline]
fn byte_unit(value: f32) -> u8 {
    const WHOLE: f32 = 8_388_608.;
    let value = value.min(255.);
    let nearest = value + WHOLE;
    (nearest.to_bits() - u32::from(nearest - WHOLE > value)) as u8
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
    unit_alpha: bool,
}

#[derive(Default)]
struct Row {
    r: Vec<f32>,
    g: Vec<f32>,
    b: Vec<f32>,
    a: Vec<f32>,
    opaque: bool,
}

#[derive(Default)]
pub(super) struct Kept {
    rows: [Option<usize>; 2],
    colors: [Row; 2],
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
        let mut unit_alpha = true;
        let columns: Vec<_> = columns
            .map(|x| {
                let u = (a * (x as f64 + 0.5) + dx) * width as f64;
                if !picture.is_smooth() {
                    return Column { left: (u as usize).min(width - 1), right: 0, across: 0.0 };
                }
                let u = (u - 0.5).min((width - 1) as f64).max(0.0);
                let left = u as usize;
                let across = (u - left as f64) as f32;
                unit_alpha &= (1.0 - across) + across == 1.0;
                Column { left, right: (left + 1).min(width - 1), across }
            })
            .collect();
        Some(Self { picture, rows: [d, dy], first, columns, unit_alpha })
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
                    let color = color.map(|v| BYTE_SHARE[usize::from(v)]);
                    put(pixel, color, color[3]);
                }
            }
            return;
        }
        let v = (v - 0.5).min((height - 1) as f64).max(0.0);
        let top = v as usize;
        let down = (v - top as f64) as f32;
        let keep = 1.0 - down;
        let bottom = (top + 1).min(height - 1);
        if kept.rows[0] != Some(top) {
            kept.rows.swap(0, 1);
            kept.colors.swap(0, 1);
        }
        if kept.rows[0] != Some(top) {
            kept.rows[0] = Some(top);
            self.interpolate(source(top), &mut kept.colors[0]);
        }
        if bottom != top && kept.rows[1] != Some(bottom) {
            kept.rows[1] = Some(bottom);
            self.interpolate(source(bottom), &mut kept.colors[1]);
        }
        let upper = &kept.colors[0];
        if upper.opaque && (bottom == top || down == 0.0) {
            for (((pixel, &r), &g), &b) in out
                .iter_mut()
                .zip(&upper.r[part.clone()])
                .zip(&upper.g[part.clone()])
                .zip(&upper.b[part])
            {
                *pixel = [byte_unit(r * 255.0 + 0.5), byte_unit(g * 255.0 + 0.5), byte_unit(b * 255.0 + 0.5), 255];
            }
            return;
        }
        let lower = if bottom == top { upper } else { &kept.colors[1] };
        if upper.opaque && lower.opaque && keep + down == 1.0 {
            for (pixel, (((((&ur, &ug), &ub), &lr), &lg), &lb)) in out.iter_mut().zip(
                upper.r[part.clone()]
                    .iter()
                    .zip(&upper.g[part.clone()])
                    .zip(&upper.b[part.clone()])
                    .zip(&lower.r[part.clone()])
                    .zip(&lower.g[part.clone()])
                    .zip(&lower.b[part]),
            ) {
                *pixel = [
                    byte_unit((ur * keep + lr * down) * 255.0 + 0.5),
                    byte_unit((ug * keep + lg * down) * 255.0 + 0.5),
                    byte_unit((ub * keep + lb * down) * 255.0 + 0.5),
                    255,
                ];
            }
            return;
        }
        for (i, pixel) in out.iter_mut().enumerate() {
            let at = part.start + i;
            let ua = if upper.opaque { 1.0 } else { upper.a[at] };
            let la = if lower.opaque { 1.0 } else { lower.a[at] };
            let color = [
                upper.r[at] * keep + lower.r[at] * down,
                upper.g[at] * keep + lower.g[at] * down,
                upper.b[at] * keep + lower.b[at] * down,
                ua * keep + la * down,
            ];
            put(pixel, color, color[3]);
        }
    }

    fn interpolate(&self, row: &[[u8; 4]], dst: &mut Row) {
        let len = self.columns.len();
        dst.r.resize(len, 0.0);
        dst.g.resize(len, 0.0);
        dst.b.resize(len, 0.0);
        let mut alpha_mask = 255u8;
        for (((r, g), b), column) in dst.r.iter_mut().zip(&mut dst.g).zip(&mut dst.b).zip(&self.columns) {
            let (left, right) = (row[column.left], row[column.right]);
            let across = column.across;
            let keep = 1.0 - across;
            alpha_mask &= left[3] & right[3];
            *r = BYTE_SHARE[usize::from(left[0])] * keep + BYTE_SHARE[usize::from(right[0])] * across;
            *g = BYTE_SHARE[usize::from(left[1])] * keep + BYTE_SHARE[usize::from(right[1])] * across;
            *b = BYTE_SHARE[usize::from(left[2])] * keep + BYTE_SHARE[usize::from(right[2])] * across;
        }
        if alpha_mask == 255 && self.unit_alpha {
            dst.opaque = true;
            return;
        }
        dst.a.resize(len, 0.0);
        let mut all_one = true;
        for (a, column) in dst.a.iter_mut().zip(&self.columns) {
            let (left, right) = (row[column.left][3], row[column.right][3]);
            let across = column.across;
            let keep = 1.0 - across;
            let value = BYTE_SHARE[usize::from(left)] * keep + BYTE_SHARE[usize::from(right)] * across;
            all_one &= value == 1.0;
            *a = value;
        }
        dst.opaque = all_one;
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
