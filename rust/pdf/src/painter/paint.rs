use super::{
    Canvas, Clip, Color, ColorSpace, DEEPEST, Dict, Ink, Matrix, Object, PageBox, Painter, Reference, Sheet, State,
    Stream, Transfer, named, number, polygon,
};
use crate::{
    budget::{Budget, nearest},
    canvas::Brush,
    function::{Function, OUTPUTS, truncated},
    shading::Shading,
};
use path_raster::Blend;
use std::rc::Rc;

pub(super) struct Tint<'a> {
    pattern: Reference,
    matrix: Matrix,
    color: Color,
    paint: Paint<'a>,
}

#[derive(Clone)]
pub(super) enum Paint<'a> {
    Solid(Color),
    Shade(Rc<Shading<'a>>),
    Tile(Rc<Tile>),
}

pub(super) struct Tile {
    back: Matrix,
    left: f64,
    bottom: f64,
    across: f64,
    up: f64,
    width: usize,
    height: usize,
    sheet: Sheet,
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

#[inline(always)]
fn tile_index(u: f64, size: f64, max: i64) -> usize {
    let floor = if u.abs() < 4_503_599_627_370_496.0 {
        let whole = u as i64 as f64;
        if whole > u { whole - 1.0 } else { whole }
    } else {
        u.floor()
    };
    nearest((u - floor) * size, 0, max) as usize
}

#[inline(always)]
fn tile_color(pixel: [u8; 4]) -> Color {
    match pixel[3] {
        0 => [0.; 4],
        255 => [
            BYTE_SHARE[usize::from(pixel[0])],
            BYTE_SHARE[usize::from(pixel[1])],
            BYTE_SHARE[usize::from(pixel[2])],
            1.0,
        ],
        a => {
            let alpha = f32::from(a);
            [
                f32::from(pixel[0]) / alpha,
                f32::from(pixel[1]) / alpha,
                f32::from(pixel[2]) / alpha,
                BYTE_SHARE[usize::from(a)],
            ]
        }
    }
}

impl Tile {
    fn row(&self, x: usize, y: usize, out: &mut [Color]) {
        if out.is_empty() {
            return;
        }
        let pixels = self.sheet.values().as_chunks::<4>().0;
        let width = self.width;
        let width_f = width as f64;
        let height_f = self.height as f64;
        let max_col = width as i64 - 1;
        let max_row = self.height as i64 - 1;
        let [m0, m1, m2, m3, m4, m5] = self.back.0;
        let py = y as f64 + 0.5;
        if m1 == 0.0 && m2 == 0.0 {
            let row = tile_index((m3 * py + m5 - self.bottom) / self.up, height_f, max_row);
            let row_pixels = &pixels[row * width..][..width];
            for (column, color) in (x..).zip(out) {
                let a = m0 * (column as f64 + 0.5) + m4;
                let col = tile_index((a - self.left) / self.across, width_f, max_col);
                *color = tile_color(row_pixels[col]);
            }
            return;
        }
        for (column, color) in (x..).zip(out) {
            let [a, b] = self.back.apply([column as f64 + 0.5, py]);
            let col = tile_index((a - self.left) / self.across, width_f, max_col);
            let row = tile_index((b - self.bottom) / self.up, height_f, max_row);
            *color = tile_color(pixels[row * width + col]);
        }
    }
}

impl Brush for Paint<'_> {
    fn solid(&self) -> Option<Color> {
        if let Self::Solid(c) = self { Some(*c) } else { None }
    }
    fn row(&self, x: usize, y: usize, out: &mut [Color], budget: &mut Budget<'_>) {
        match self {
            Self::Solid(color) => out.fill(*color),
            Self::Shade(shade) => shade.row(x, y, out, budget),
            Self::Tile(tile) => tile.row(x, y, out),
        }
    }
    fn opaque_row(&self, x: usize, y: usize, out: &mut [[u8; 4]]) -> bool {
        matches!(self,Self::Shade(s) if s.opaque_row(x,y,out))
    }
}

pub(super) fn transferred(transfer: &Option<Rc<Transfer>>, mut color: Color) -> Color {
    if let Some(curves) = transfer {
        for (level, curve) in color.iter_mut().zip(curves.iter()) {
            *level = f32::from(curve[usize::from(truncated(*level * 255. + 0.5))]) / 255.;
        }
    }
    color
}

impl<'a> Painter<'_, 'a> {
    pub(super) fn color(&mut self, word: &str, values: &[Object<'a>], resources: &Dict<'a>) {
        let stroke = word.as_bytes()[0].is_ascii_uppercase();
        let target = if stroke { &mut self.state.stroke } else { &mut self.state.fill };
        match word {
            "CS" | "cs" => {
                let Some(space) = ColorSpace::read(values.last(), resources, self.file) else { return };
                let color = space.color(&space.start(), &mut self.file.budget);
                *target = Ink::new(space, color);
            }
            "SC" | "sc" | "SCN" | "scn" => {
                let nums: Vec<_> = values.iter().filter_map(Object::number).collect();
                if let ColorSpace::Pattern(base) = target.space.as_ref() {
                    target.pattern = named(self.file, resources, "Pattern", values.last());
                    if let Some(base) = base {
                        target.color = base.color(&nums, &mut self.file.budget);
                    }
                } else {
                    target.color = target.space.color(&nums, &mut self.file.budget);
                }
            }
            _ => {
                let space = match word {
                    "g" | "G" => ColorSpace::Gray,
                    "rg" | "RG" => ColorSpace::Rgb,
                    _ => ColorSpace::Cmyk,
                };
                let n = space.components();
                let mut components = [0.; 4];
                for (i, slot) in components[..n].iter_mut().enumerate() {
                    *slot = number(values, i);
                }
                let color = space.color(&components[..n], &mut self.file.budget);
                *target = Ink::new(space, color);
            }
        }
    }

    pub(super) fn transfer(&mut self, object: &Object<'a>) -> Option<Rc<Transfer>> {
        let value = self.file.resolve(Some(object));
        if value.name().is_some() {
            return None;
        }
        let parts = match self.file.array(Some(&value)) {
            Some(list) if list.len() >= 3 => [list[0].clone(), list[1].clone(), list[2].clone()],
            Some(_) => return None,
            None => [object.clone(), object.clone(), object.clone()],
        };
        let key = match parts.each_ref().map(Object::reference) {
            [Some(red), Some(green), Some(blue)] => Some([red, green, blue]),
            _ => None,
        };
        if let Some((known, curves)) = &self.curves
            && Some(*known) == key
        {
            return Some(curves.clone());
        }
        let mut curves = [[0; 256]; 3];
        for (curve, part) in curves.iter_mut().zip(&parts) {
            let function = Function::read(Some(part), self.file)?;
            let mut output = [0.; OUTPUTS];
            for (level, out) in curve.iter_mut().enumerate() {
                let input = [level as f64 / 255.];
                let value = function.evaluate(&input, &mut output, &mut self.file.budget).first().copied();
                *out = truncated(value.unwrap_or(input[0]) as f32 * 255. + 0.5);
            }
        }
        let curves = Rc::new(curves);
        self.curves = key.map(|key| (key, curves.clone()));
        Some(curves)
    }

    pub(super) fn paint(&mut self, ink: &Ink<'a>, resources: &Dict<'a>) -> Option<Paint<'a>> {
        if !matches!(ink.space.as_ref(), ColorSpace::Pattern(_)) {
            return Some(Paint::Solid(transferred(&self.state.transfer, ink.color)));
        }
        let object = ink.pattern.as_ref();
        let values = self.file.dictionary(object)?;
        let matrix = Matrix(self.file.matrix(values.get("Matrix"))) * self.base;
        let id = object.and_then(Object::reference);
        if let Some(tint) = &self.tint
            && Some(tint.pattern) == id
            && tint.matrix == matrix
            && tint.color == ink.color
        {
            return Some(tint.paint.clone());
        }
        let paint = if self.file.integer(values.get("PatternType")) == Some(2) {
            let shade = Shading::read(
                values.get("Shading"),
                resources,
                self.file,
                matrix,
                self.canvas.width,
                self.canvas.height,
                true,
            )?;
            Paint::Shade(Rc::new(shade))
        } else {
            let s = self.file.stream(object)?;
            Paint::Tile(Rc::new(self.tiles(&s, matrix, ink, resources)?))
        };
        if let Some(pattern) = id {
            self.tint = Some(Tint { pattern, matrix, color: ink.color, paint: paint.clone() });
        }
        Some(paint)
    }

    fn tiles(&mut self, s: &Stream<'a>, matrix: Matrix, ink: &Ink<'a>, resources: &Dict<'a>) -> Option<Tile> {
        let dict = &s.dictionary;
        let bounds = self.file.bounds(dict.get("BBox"))?;
        let back = matrix.inverse()?;
        if bounds.is_empty() || self.depth >= 8 {
            return None;
        }
        let step = |n: Option<f64>, size: f64| {
            let n = n.unwrap_or(size).abs();
            if n < 1e-6 { size } else { n }
        };
        let across = step(self.file.number(dict.get("XStep")), bounds.width());
        let up = step(self.file.number(dict.get("YStep")), bounds.height());
        let [a, b, c, d, ..] = matrix.0;
        let (wide, tall) = ((a * a + b * b).sqrt() * across, (c * c + d * d).sqrt() * up);
        if !wide.is_finite() || !tall.is_finite() {
            return None;
        }
        let width = nearest(wide.ceil(), 1, 3000) as usize;
        let height = nearest(tall.ceil(), 1, 3000) as usize;
        let canvas = Canvas::new(width, height, &mut self.file.budget)?;
        let (sx, sy) = (width as f64 / across, height as f64 / up);
        let mut painter = Painter::new(self.file, canvas, Matrix::default(), false, self.source);
        painter.depth = self.depth + 1;
        painter.fonts = self.fonts.clone();
        let data = painter.file.data(s).unwrap_or_else(|| crate::Bytes::new(&[]));
        let own = painter.file.dictionary(dict.get("Resources"));
        let left = nearest(-((bounds.width() - 1e-6) / across).floor(), -4, 0);
        let down = nearest(-((bounds.height() - 1e-6) / up).floor(), -4, 0);
        for row in down..=0 {
            for col in left..=0 {
                let place = Matrix([
                    sx,
                    0.,
                    0.,
                    sy,
                    (col as f64 * across - bounds.left) * sx,
                    (row as f64 * up - bounds.bottom) * sy,
                ]);
                painter.state = State::new(place, painter.canvas.whole());
                painter.base = place;
                if painter.file.integer(dict.get("PaintType")) == Some(2) {
                    painter.state.fill.color = ink.color;
                    painter.state.stroke.color = ink.color;
                    painter.inked = true;
                }
                painter.clip_box(bounds);
                painter.run(data.clone(), own.as_ref().unwrap_or(resources));
            }
        }
        Some(Tile {
            back,
            left: bounds.left,
            bottom: bounds.bottom,
            across,
            up,
            width,
            height,
            sheet: painter.canvas.into_sheet(),
        })
    }

    fn clip_box(&mut self, bounds: PageBox) {
        let points = polygon(bounds.corners().map(|p| self.state.matrix.apply(p)));
        self.state.clip = self.canvas.clip(&points, false, &self.state.clip, &mut self.file.budget);
    }

    pub(super) fn shade(&mut self, object: Option<&Object<'a>>, resources: &Dict<'a>) {
        let matrix = self.state.matrix;
        let Some(shade) =
            Shading::read(object, resources, self.file, matrix, self.canvas.width, self.canvas.height, false)
        else {
            return;
        };
        let clip = &self.state.clip;
        let area = if let Some(bounds) = shade.bounds {
            bounds.corners().map(|p| matrix.apply(p))
        } else {
            PageBox {
                left: clip.left as f64,
                bottom: clip.top as f64,
                right: clip.right as f64,
                top: clip.bottom as f64,
            }
            .corners()
        };
        self.canvas.fill(
            &polygon(area),
            false,
            &shade,
            self.state.fill_alpha,
            self.state.blend,
            clip,
            self.state.mask.as_ref(),
            &mut self.file.budget,
        );
    }

    pub(super) fn form(&mut self, s: &Stream<'a>, id: Option<Reference>, resources: &Dict<'a>) {
        if self.depth >= DEEPEST || id.is_some_and(|key| !self.open_forms.insert(key)) {
            return;
        }
        if let Some(data) = self.file.data(s) {
            let outer = self.state.clone();
            let parent = self.base;
            let dict = &s.dictionary;
            let own = self.file.dictionary(dict.get("Resources"));
            let own = own.as_ref().unwrap_or(resources);
            self.state.matrix = Matrix(self.file.matrix(dict.get("Matrix"))) * self.state.matrix;
            if let Some(bounds) = self.file.bounds(dict.get("BBox")) {
                self.clip_box(bounds);
            }
            if self.text_only || !self.state.clip.is_empty() {
                let group = self
                    .file
                    .dictionary(dict.get("Group"))
                    .filter(|g| self.file.name(g.get("S")).as_deref() == Some(b"Transparency"));
                let separate = group.is_some_and(|g| {
                    !self.text_only
                        && (self.state.fill_alpha < 1.
                            || self.state.blend != Blend::Normal
                            || self.state.mask.is_some()
                            || self.file.resolve(g.get("I")).flag() == Some(true) && own.get("ExtGState").is_some())
                });
                self.base = self.state.matrix;
                if separate && self.canvas.begin(&mut self.file.budget) {
                    let clip = &self.state.clip;
                    let frame = Clip::new(clip.left, clip.top, clip.right, clip.bottom);
                    self.state.fill_alpha = 1.;
                    self.state.stroke_alpha = 1.;
                    self.state.blend = Blend::Normal;
                    self.state.mask = None;
                    self.run(data, own);
                    let layer = self.canvas.end();
                    self.canvas.lay(
                        &layer,
                        outer.fill_alpha,
                        outer.blend,
                        &frame,
                        outer.mask.as_ref(),
                        &mut self.file.budget,
                    );
                    self.canvas.reuse(layer, &frame);
                } else {
                    self.run(data, own);
                }
            }
            self.state = outer;
            self.base = parent;
        }
        if let Some(key) = id {
            self.open_forms.remove(&key);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_row(tile: &Tile, x: usize, y: usize, out: &mut [Color]) {
        let pixels = tile.sheet.values();
        let index = |u: f64, n: usize| nearest((u - u.floor()) * n as f64, 0, n as i64 - 1) as usize;
        for (column, color) in (x..).zip(out) {
            let [a, b] = tile.back.apply([column as f64 + 0.5, y as f64 + 0.5]);
            let col = index((a - tile.left) / tile.across, tile.width);
            let row = index((b - tile.bottom) / tile.up, tile.height);
            let i = (row * tile.width + col) * 4;
            let alpha = f32::from(pixels[i + 3]);
            *color = if alpha > 0. {
                [
                    f32::from(pixels[i]) / alpha,
                    f32::from(pixels[i + 1]) / alpha,
                    f32::from(pixels[i + 2]) / alpha,
                    alpha / 255.,
                ]
            } else {
                [0.; 4]
            };
        }
    }

    #[test]
    fn tile_row_matches_reference_bits() {
        let width = 16;
        let height = 16;
        let mut pixels = Vec::with_capacity(width * height * 4);
        for i in 0..width * height {
            let a = match i % 4 {
                0 => 0,
                1 => 255,
                _ => (i as u8).wrapping_mul(37).max(1).min(254),
            };
            pixels.extend_from_slice(&[
                (i as u8).wrapping_mul(13) & a,
                (i as u8).wrapping_mul(29) & a,
                (i as u8).wrapping_mul(53) & a,
                a,
            ]);
        }
        let budget = Budget::new(1 << 20, &|| false);
        let hold = budget.hold(pixels.len()).expect("hold");
        let sheet = Sheet::new(pixels, hold);
        let matrices = [
            Matrix([1.0, 0.0, 0.0, 1.0, 0.0, 0.0]),
            Matrix([-1.25, 0.0, 0.0, 0.75, -13.5, 4.25]),
            Matrix([0.0, 0.0, 0.0, -0.0, -0.0, -0.0]),
            Matrix([0.866_025_4, 0.5, -0.5, 0.866_025_4, 2.5, -7.25]),
            Matrix([1.0, 0.0, 0.25, 1.0, 0.0, 0.0]),
        ];
        for back in matrices {
            let tile = Tile {
                back,
                left: 0.0,
                bottom: 0.0,
                across: 16.0,
                up: 16.0,
                width,
                height,
                sheet: sheet.clone(),
            };
            let mut empty = [];
            tile.row(0, 0, &mut empty);
            for y in [0, 7, 15, 100] {
                let mut got = vec![[0.0; 4]; 64];
                let mut expected = vec![[0.0; 4]; 64];
                tile.row(3, y, &mut got);
                reference_row(&tile, 3, y, &mut expected);
                for (g, e) in got.iter().zip(&expected) {
                    assert_eq!(g.map(f32::to_bits), e.map(f32::to_bits));
                }
            }
        }
        for u in [
            0.0,
            -0.0,
            0.5,
            -0.5,
            -1.0,
            1.0,
            -1e-17,
            4_503_599_627_370_496.0,
            -4_503_599_627_370_496.5,
            f64::INFINITY,
            f64::NEG_INFINITY,
            f64::NAN,
        ] {
            let expected = nearest((u - u.floor()) * 16.0, 0, 15) as usize;
            assert_eq!(tile_index(u, 16.0, 15), expected, "u={u}");
        }
        for a in 0..=255u8 {
            assert_eq!(BYTE_SHARE[usize::from(a)].to_bits(), (f32::from(a) / 255.0).to_bits());
        }
    }
}
