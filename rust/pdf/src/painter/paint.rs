use super::{
    Canvas, Clip, Color, ColorSpace, DEEPEST, Dict, Ink, Matrix, Object, PageBox, Painter, Reference, Sheet, State,
    Stream, named, number, polygon,
};
use crate::{
    budget::{Budget, nearest},
    canvas::Brush,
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

impl Tile {
    fn row(&self, x: usize, y: usize, out: &mut [Color]) {
        let pixels = self.sheet.values();
        let index = |u: f64, n: usize| nearest((u - u.floor()) * n as f64, 0, n as i64 - 1) as usize;
        for (column, color) in (x..).zip(out) {
            let [a, b] = self.back.apply([column as f64 + 0.5, y as f64 + 0.5]);
            let col = index((a - self.left) / self.across, self.width);
            let row = index((b - self.bottom) / self.up, self.height);
            let i = (row * self.width + col) * 4;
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

    pub(super) fn paint(&mut self, ink: &Ink<'a>, resources: &Dict<'a>) -> Option<Paint<'a>> {
        if !matches!(ink.space.as_ref(), ColorSpace::Pattern(_)) {
            return Some(Paint::Solid(ink.color));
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
        let Some(shade) = Shading::read(object, resources, self.file, matrix, self.canvas.width, self.canvas.height)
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
