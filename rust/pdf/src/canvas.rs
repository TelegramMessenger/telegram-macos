mod blend;
#[cfg(test)]
mod canvas_tests;
mod clip;
mod image;

pub(crate) use clip::Clip;
pub(crate) use image::{PictureBrush, Stencil};

use crate::{
    MAX_PIXELS,
    budget::{Budget, Hold, PAGE_WORK},
    color::Color,
    matrix::Matrix,
    work::{bands, threads},
};
use blend::{Buffers, Fill, Ink};
use image::Straight;
use path_raster::{Bend, Blend, Contours, Coverage, Lines, Part, Point, Rule};
use std::{ops::Range, rc::Rc};

pub(crate) const TOLERANCE: f64 = 0.08;
pub(crate) const MOST_POINTS: usize = 1 << 22;

#[derive(Clone)]
pub(crate) struct Contour {
    pub points: Vec<Point>,
    pub closed: bool,
}

impl Contour {
    pub fn new(point: Point) -> Self {
        Self { points: vec![point], closed: false }
    }

    pub fn line(&mut self, end: Point) {
        let Some(&start) = self.points.last() else {
            self.points.push(end);
            return;
        };
        let [x, y] = [(end[0] - start[0]) / 3.0, (end[1] - start[1]) / 3.0];
        self.points.extend([[start[0] + x, start[1] + y], [end[0] - x, end[1] - y], end]);
    }

    pub fn parts(&self) -> (&[Point], bool) {
        (&self.points, self.closed)
    }
}

pub(crate) fn lines<'a>(
    path: impl IntoIterator<Item = (&'a [Point], bool)>,
    matrix: Matrix,
    tolerance: f64,
    budget: &mut Budget<'_>,
) -> Lines {
    let mut lines = Lines::new();
    flatten_into(path, matrix, tolerance, budget, &mut lines);
    lines
}

pub(crate) fn flatten_into<'a>(
    path: impl IntoIterator<Item = (&'a [Point], bool)>,
    matrix: Matrix,
    tolerance: f64,
    budget: &mut Budget<'_>,
    lines: &mut Lines,
) {
    lines.clear();
    let mut total = 0;
    for (points, closed) in path {
        let Some((&start, rest)) = points.split_first() else { continue };
        let mut from = matrix.apply(start);
        lines.start(from);
        let before = total;
        for &[first, second, end] in rest.as_chunks::<3>().0 {
            if total >= MOST_POINTS {
                break;
            }
            let to = matrix.apply(end);
            let bend = Bend::new(from, matrix.apply(first), matrix.apply(second), to, tolerance);
            total += bend.parts();
            if bend.parts() == 1 {
                lines.line(to, false);
            } else {
                lines.curve(&bend);
            }
            from = to;
        }
        if closed {
            lines.close();
        }
        if !budget.charge(total - before + 1, 64) || total >= MOST_POINTS {
            *lines = Lines::new();
            return;
        }
    }
}

#[derive(Clone)]
pub(crate) struct Sheet {
    values: Rc<Vec<u8>>,
    _hold: Rc<Hold>,
}

impl Sheet {
    pub fn new(values: Vec<u8>, hold: Hold) -> Self {
        Self { values: Rc::new(values), _hold: Rc::new(hold) }
    }

    pub fn values(&self) -> &[u8] {
        &self.values
    }
}

pub(crate) trait Brush {
    fn solid(&self) -> Option<Color> {
        None
    }

    fn row(&self, x: usize, y: usize, out: &mut [Color], budget: &mut Budget<'_>);

    fn opaque_row(&self, _x: usize, _y: usize, _out: &mut [[u8; 4]]) -> bool {
        false
    }

    fn straight(&self, _columns: Range<usize>) -> Option<Straight<'_>> {
        None
    }

    fn apart(&self) -> Option<Box<dyn Brush + Sync + '_>> {
        None
    }
}

impl Brush for Color {
    fn solid(&self) -> Option<Color> {
        Some(*self)
    }

    fn row(&self, _: usize, _: usize, out: &mut [Color], _: &mut Budget<'_>) {
        out.fill(*self);
    }
}

pub(crate) struct Canvas {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u8>,
    hold: Rc<Hold>,
    layers: Vec<(Vec<u8>, Rc<Hold>)>,
    spare: Vec<u8>,
    raster: Raster,
    buffers: Buffers,
}

impl Canvas {
    pub fn new(width: usize, height: usize, budget: &mut Budget<'_>) -> Option<Self> {
        let count = width.checked_mul(height)?;
        if count == 0 || count > MAX_PIXELS {
            return None;
        }
        let hold = budget.hold(count * 4)?;
        if !budget.spend(count) {
            return None;
        }
        Some(Self {
            width,
            height,
            pixels: vec![0; count * 4],
            hold: Rc::new(hold),
            layers: Vec::new(),
            spare: Vec::new(),
            raster: Raster::default(),
            buffers: Buffers::default(),
        })
    }

    pub fn whole(&self) -> Clip {
        Clip::new(0, 0, self.width, self.height)
    }

    pub fn erase(&mut self, color: u8) {
        self.pixels.fill(color);
    }

    pub fn flatten(&mut self) {
        for pixel in self.pixels.as_chunks_mut::<4>().0 {
            let paper = 255 - pixel[3];
            *pixel = pixel.map(|v| v.saturating_add(paper));
        }
    }

    pub fn has_layers(&self) -> bool {
        !self.layers.is_empty()
    }

    pub fn begin(&mut self, budget: &mut Budget<'_>) -> bool {
        if self.layers.len() >= 6 {
            return false;
        }
        let Some(next) = budget.hold(self.pixels.len()) else { return false };
        if !budget.spend(self.width * self.height) {
            return false;
        }
        let spare = std::mem::take(&mut self.spare);
        let fresh = if spare.is_empty() { vec![0; self.pixels.len()] } else { spare };
        let pixels = std::mem::replace(&mut self.pixels, fresh);
        let hold = std::mem::replace(&mut self.hold, Rc::new(next));
        self.layers.push((pixels, hold));
        true
    }

    pub fn end(&mut self) -> Sheet {
        let Some((pixels, hold)) = self.layers.pop() else {
            return Sheet { values: Rc::new(self.pixels.clone()), _hold: self.hold.clone() };
        };
        Sheet {
            values: Rc::new(std::mem::replace(&mut self.pixels, pixels)),
            _hold: std::mem::replace(&mut self.hold, hold),
        }
    }

    pub fn reuse(&mut self, layer: Sheet, frame: &Clip) {
        if let Ok(mut pixels) = Rc::try_unwrap(layer.values)
            && pixels.len() == self.pixels.len()
            && !frame.is_empty()
        {
            for y in frame.top..frame.bottom {
                let row = y * self.width;
                pixels[(row + frame.left) * 4..(row + frame.right) * 4].fill(0);
            }
            self.spare = pixels;
        }
    }

    pub fn into_sheet(self) -> Sheet {
        Sheet { values: Rc::new(self.pixels), _hold: self.hold }
    }

    #[expect(clippy::too_many_arguments)]
    pub fn fill(
        &mut self,
        polygons: &Contours,
        even_odd: bool,
        brush: &impl Brush,
        alpha: f32,
        blend: Blend,
        clip: &Clip,
        mask: Option<&Sheet>,
        budget: &mut Budget<'_>,
    ) {
        if clip.is_empty() || alpha <= 0.0 || budget.left() == 0 {
            return;
        }
        let Some(area) = bounds(polygons, clip) else { return };
        let solid = brush.solid();
        let cost = if blend == Blend::Normal { 1 } else { 4 } + if solid.is_none() { 8 } else { 0 };
        let mask = mask.map(Sheet::values);
        let straight = brush.straight(area.left..area.right);
        if let Some([right, bottom]) = integer_box(polygons, area)
            && let Some(brush) = brush.apart()
        {
            let Area { left, top, .. } = area;
            if !budget.charge((bottom - top + 1) * 2, 96) {
                return;
            }
            let (width, len, straight) = (self.width, right - left, straight.as_ref());
            let pixels = &mut self.pixels.as_chunks_mut::<4>().0[top * width..bottom * width];
            let allowed = |mut rows: Range<usize>| {
                let count = rows.len();
                rows.position(|_| !budget.charge(area.right - left, cost)).unwrap_or(count)
            };
            bands(pixels, width, threads(len * (bottom - top)), allowed, |first, pixels| {
                let top = top + first;
                let rows = top..top + pixels.len() / width;
                let mut buffers = Buffers::default();
                let (brush, buffers) = (&*brush, &mut buffers);
                let mut fill =
                    Fill { pixels, top, width, buffers, brush, straight, solid: None, blend, alpha, clip, mask };
                let mut budget = Budget::new(PAGE_WORK, &|| false);
                for y in rows {
                    fill.paint(Span { x: left, y, len, covers: Covers::Uniform(1.0) }, &mut budget);
                }
            });
            return;
        }
        self.buffers.kept.forget();
        let mut fill = Fill {
            pixels: self.pixels.as_chunks_mut::<4>().0,
            top: 0,
            width: self.width,
            buffers: &mut self.buffers,
            brush,
            straight: straight.as_ref(),
            solid: solid.map(Ink::new),
            blend,
            alpha,
            clip,
            mask,
        };
        self.raster.scan(polygons, even_odd, area, cost, budget, |span, budget| fill.paint(span, budget));
    }
}

#[derive(Clone, Copy)]
struct Area {
    left: usize,
    top: usize,
    right: usize,
    bottom: usize,
}

fn bounds(polygons: &Contours, clip: &Clip) -> Option<Area> {
    let mut low = [f64::INFINITY; 2];
    let mut high = [f64::NEG_INFINITY; 2];
    for point in polygons.points() {
        for i in 0..2 {
            low[i] = low[i].min(point[i]);
            high[i] = high[i].max(point[i]);
        }
    }
    if !low.into_iter().chain(high).all(f64::is_finite) {
        return None;
    }
    let left = clip.left.max(low[0].floor() as usize);
    let top = clip.top.max(low[1].floor() as usize);
    let right = clip.right.min((high[0].floor() + 1.0) as usize);
    let bottom = clip.bottom.min((high[1].floor() + 1.0) as usize);
    (left < right && top < bottom).then_some(Area { left, top, right, bottom })
}

#[derive(Clone, Copy)]
enum Covers<'a> {
    Uniform(f32),
    Cells(&'a [f32]),
}

#[derive(Clone, Copy)]
struct Span<'a> {
    x: usize,
    y: usize,
    len: usize,
    covers: Covers<'a>,
}

#[derive(Default)]
struct Raster {
    local: Contours,
    small: Vec<(usize, usize, Coverage<16>)>,
    next: usize,
}

impl Raster {
    fn scan(
        &mut self,
        polygons: &Contours,
        even_odd: bool,
        area: Area,
        cost: usize,
        budget: &mut Budget<'_>,
        mut visit: impl FnMut(Span<'_>, &mut Budget<'_>),
    ) {
        let Area { left, top, right, bottom } = area;
        let (width, height) = (right - left, bottom - top);
        if let Some([end, last]) = integer_box(polygons, area) {
            if end <= left || last <= top || !budget.charge((last - top + 1) * 2, 96) {
                return;
            }
            for y in top..last {
                if cost != 0 && !budget.charge(width, cost) {
                    return;
                }
                visit(Span { x: left, y, len: end - left, covers: Covers::Uniform(1.0) }, budget);
            }
            return;
        }
        let short = polygons.points().len() <= 128 && polygons.len() <= 128;
        let mut temporary;
        let coverage = if short && width <= 32 && height <= 32 {
            let index = if let Some(index) = self.small.iter().position(|&(w, h, _)| (w, h) == (width, height)) {
                index
            } else if self.small.len() < 32 {
                self.small.push((width, height, Coverage::new(width, height)));
                self.small.len() - 1
            } else {
                let index = self.next;
                self.small[index] = (width, height, Coverage::new(width, height));
                self.next = (index + 1) % self.small.len();
                index
            };
            &mut self.small[index].2
        } else {
            temporary = Coverage::new(width, height);
            &mut temporary
        };
        let mut translated = Contours::new();
        let local = if left == 0 && top == 0 {
            polygons
        } else {
            let local = if short { &mut self.local } else { &mut translated };
            local.clear();
            for polygon in polygons.iter() {
                local.push(polygon.iter().map(|&[x, y]| [x - left as f64, y - top as f64]));
            }
            local
        };
        let count = coverage.take(local, if even_odd { Rule::EvenOdd } else { Rule::NonZero });
        if !budget.charge(count, 96) {
            return;
        }
        let mut rows = coverage.rows();
        while let Some(row) = rows.next_row() {
            if cost != 0 && !budget.charge(row.columns().len(), cost) {
                break;
            }
            let y = top + row.row;
            for part in row.parts() {
                let (start, len, covers) = match part {
                    Part::Even { start, end, cover } => (start, end - start, Covers::Uniform(cover)),
                    Part::Cells { start, covers } => (start, covers.len(), Covers::Cells(covers)),
                };
                visit(Span { x: left + start, y, len, covers }, budget);
            }
        }
    }
}

fn integer_box(polygons: &Contours, area: Area) -> Option<[usize; 2]> {
    if polygons.len() != 1 {
        return None;
    }
    let points = polygons.points();
    let &[a, b, c, d, ref rest @ ..] = points else { return None };
    if !(rest.is_empty() || rest == [a])
        || !(a[0] == b[0] && b[1] == c[1] && c[0] == d[0] && d[1] == a[1]
            || a[1] == b[1] && b[0] == c[0] && c[1] == d[1] && d[0] == a[0])
        || a[0] == c[0]
        || a[1] == c[1]
        || !a.into_iter().chain(c).all(|v| v.fract() == 0.0)
    {
        return None;
    }
    let right = (a[0].max(c[0]) as usize).min(area.right);
    let bottom = (a[1].max(c[1]) as usize).min(area.bottom);
    (right > area.left && bottom > area.top).then_some([right, bottom])
}
