mod mesh;
#[cfg(test)]
mod tests;

use crate::{
    Dict, File, Object, PageBox,
    budget::{Bill, Budget},
    canvas::Brush,
    color::{Color, ColorSpace},
    function::{Function, LANES, Row},
    matrix::Matrix,
};
use mesh::{Mesh, Sheet};
use path_raster::Point;
use std::{cell::RefCell, collections::VecDeque, rc::Rc};

const MOST_KNOWN: usize = 64;
const LEAST_ROW: usize = 4;

pub(crate) struct Shading<'a> {
    pub(crate) bounds: Option<PageBox>,
    back: Matrix,
    clear: Color,
    kind: Kind<'a>,
}

struct Known<'a> {
    values: Dict<'a>,
    resources: Dict<'a>,
    backed: bool,
    shading: Shading<'a>,
    bill: Bill,
}

impl<'a> Known<'a> {
    fn is_for(&self, values: &Dict<'a>, resources: &Dict<'a>, backed: bool) -> bool {
        self.backed == backed
            && Rc::ptr_eq(&self.values.0, &values.0)
            && Rc::ptr_eq(&self.resources.0, &resources.0)
    }
}

#[derive(Default)]
pub(crate) struct Gradients<'a>(VecDeque<Known<'a>>);

impl<'a> Gradients<'a> {
    fn insert(&mut self, known: Known<'a>) {
        if self.0.len() == MOST_KNOWN {
            self.0.pop_front();
        }
        self.0.push_back(known);
    }
}

enum Kind<'a> {
    Plain { place: Matrix, domain: [f64; 4], source: Box<Source<'a>>, row: Option<Box<RefCell<Row>>> },
    Line(Rc<Gradient>, f64),
    Rings(Rc<Gradient>, Circles),
    Mesh(Sheet),
}

struct Source<'a> {
    space: ColorSpace<'a>,
    function: Option<Function<'a>>,
}

impl Source<'_> {
    fn color(&self, values: &[f64], budget: &mut Budget<'_>) -> Color {
        if let Some(function) = &self.function {
            let mut output = [0.0; 32];
            self.space.color(function.evaluate(values, &mut output, budget), budget)
        } else {
            self.space.color(values, budget)
        }
    }
}

const BACKGROUND: usize = 256;
const FIXED_SCALE: f64 = (1u64 << 32) as f64;
const HALF_FIXED: i64 = 1i64 << 31;
const MAX_FIXED: i64 = (255i64 << 32) + HALF_FIXED;

enum LinePlan {
    Const(usize),
    InUnit { acc: i64, inc: i64, margin: u32, limit: u32 },
    Full { acc: i64, inc: i64, margin: u32, limit: u32, low: i64, high: i64, under: i64, over: i64 },
}

struct Gradient {
    start: Point,
    way: Point,
    extend: [bool; 2],
    colors: Box<[Color; BACKGROUND + 1]>,
    pixels: Box<[[u8; 4]; BACKGROUND + 1]>,
}

#[derive(Clone, Copy)]
struct Circles {
    first: f64,
    grow: f64,
    a: f64,
}

impl Gradient {
    fn index(share: f64) -> usize {
        (share * 255.0 + 0.5) as u8 as usize
    }

    fn line(&self, point: Point, size: f64) -> usize {
        let x = point[0] - self.start[0];
        let y = point[1] - self.start[1];
        let share = (x * self.way[0] + y * self.way[1]) / size;
        if share < 0.0 && !self.extend[0] || share > 1.0 && !self.extend[1] { BACKGROUND } else { Self::index(share) }
    }

    fn rings(&self, point: Point, rings: &Circles) -> usize {
        let x = point[0] - self.start[0];
        let y = point[1] - self.start[1];
        let Circles { first, grow, a } = *rings;
        let b = x * self.way[0] + y * self.way[1] + first * grow;
        let c = x * x + y * y - first * first;
        let (high, low) = if a.abs() < 1e-9 {
            if b == 0.0 {
                return BACKGROUND;
            }
            (c / (2.0 * b), f64::NAN)
        } else {
            let root = b * b - a * c;
            if root < 0.0 || root.is_nan() {
                return BACKGROUND;
            }
            let side = root.sqrt();
            let plus = (b + side) / a;
            let minus = (b - side) / a;
            if minus > plus { (minus, plus) } else { (plus, minus) }
        };
        for share in [high, low] {
            if first + share * grow >= 0.0 && (share >= 0.0 || self.extend[0]) && (share <= 1.0 || self.extend[1]) {
                return Self::index(share);
            }
        }
        BACKGROUND
    }
}

impl<'a> Shading<'a> {
    pub(crate) fn read(
        object: Option<&Object<'a>>,
        resources: &Dict<'a>,
        file: &mut File<'a>,
        matrix: Matrix,
        width: usize,
        height: usize,
        backed: bool,
    ) -> Option<Self> {
        let values = file.dictionary(object)?;
        if let Some(back) = matrix.inverse()
            && let Some(known) = file.gradients.0.iter().find(|known| known.is_for(&values, resources, backed))
            && file.budget.repeat(&known.bill)
        {
            return known.shading.gradient().map(|shading| Self { back, ..shading });
        }
        let (shading, bill) =
            Budget::record(file, |file| Self::build(object, &values, resources, file, matrix, [width, height], backed));
        let shading = shading?;
        if let Some(copy) = shading.gradient()
            && let Some(bill) = bill.filter(Bill::is_small)
        {
            file.gradients.insert(Known { values, resources: resources.clone(), backed, shading: copy, bill });
        }
        Some(shading)
    }

    fn gradient(&self) -> Option<Self> {
        let kind = match &self.kind {
            Kind::Line(gradient, size) => Kind::Line(gradient.clone(), *size),
            Kind::Rings(gradient, circles) => Kind::Rings(gradient.clone(), *circles),
            _ => return None,
        };
        Some(Self { kind, ..*self })
    }

    fn build(
        object: Option<&Object<'a>>,
        values: &Dict<'a>,
        resources: &Dict<'a>,
        file: &mut File<'a>,
        matrix: Matrix,
        [width, height]: [usize; 2],
        backed: bool,
    ) -> Option<Self> {
        let space = ColorSpace::read(values.get("ColorSpace"), resources, file)?;
        if space.components() == 0 {
            return None;
        }
        let function = values.get("Function").and_then(|value| Function::read(Some(value), file));
        let paper = values.get("Background").filter(|_| backed);
        let clear = file.numbers(paper).map_or([0.; 4], |v| space.color(&v, &mut file.budget));
        let bounds = file.bounds(values.get("BBox"));
        let places = file.numbers(values.get("Coords")).unwrap_or_default();
        let mut extend = [false; 2];
        if let Some(ends) = file.array(values.get("Extend")) {
            for (i, entry) in ends.iter().enumerate() {
                let flag = file.resolve(Some(entry)).flag().unwrap_or(false);
                if i < 2 && ends.len() > 1 {
                    extend[i] = flag;
                }
            }
        }
        let domain = file.numbers(values.get("Domain"));
        let domain = domain.as_deref().unwrap_or(&[0., 1.]);
        let source = Source { space, function };
        let back = matrix.inverse();
        let kind = match file.integer(values.get("ShadingType"))? {
            1 if source.function.is_some() => {
                let place = Matrix(file.matrix(values.get("Matrix"))).inverse()?;
                let domain = domain.first_chunk().copied().unwrap_or([0., 1., 0., 1.]);
                let row = source
                    .function
                    .as_ref()
                    .and_then(|function| function.row(2))
                    .map(|row| Box::new(RefCell::new(row)));
                Kind::Plain { place, domain, source: Box::new(source), row }
            }
            ty @ (2 | 3) if source.function.is_some() && places.len() >= ty as usize * 2 && domain.len() >= 2 => {
                back?;
                let colors = Box::new(std::array::from_fn(|i| {
                    if i == BACKGROUND {
                        return clear;
                    }
                    let value = domain[0] + (domain[1] - domain[0]) * i as f64 / 255.0;
                    source.color(&[value], &mut file.budget)
                }));
                let start = [places[0], places[1]];
                let way = [places[ty as usize] - start[0], places[ty as usize + 1] - start[1]];
                let size = way[0] * way[0] + way[1] * way[1];
                let pixels = Box::new(std::array::from_fn(|i| colors[i].map(|v| (v * 255.0 + 0.5) as u8)));
                let gradient = Rc::new(Gradient { start, way, extend, colors, pixels });
                if ty == 2 {
                    Kind::Line(gradient, size)
                } else {
                    let first = places[2];
                    let grow = places[5] - first;
                    Kind::Rings(gradient, Circles { first, grow, a: size - grow * grow })
                }
            }
            ty @ 4..=7 => {
                let stream = file.stream(object)?;
                let bytes = file.data(&stream)?;
                let mesh = Mesh::read(ty, &bytes, values, file, &source)?;
                back?;
                if source.function.is_none() {
                    Kind::Mesh(mesh.paint(matrix, width, height, clear, &mut file.budget)?)
                } else {
                    let decode = file.numbers(values.get("Decode"))?;
                    let (low, high) = (*decode.get(4)?, *decode.get(5)?);
                    let colors: [Color; 256] = std::array::from_fn(|i| {
                        source.color(&[low + (high - low) * i as f64 / 255.], &mut file.budget)
                    });
                    let mut sheet = mesh.paint(matrix, width, height, [0.; 4], &mut file.budget)?;
                    sheet.look_up(&colors, clear);
                    Kind::Mesh(sheet)
                }
            }
            _ => return None,
        };
        Some(Self { bounds, back: back?, clear, kind })
    }

    fn contains(&self, [x, y]: Point) -> bool {
        self.bounds.is_none_or(|b| x >= b.left && x <= b.right && y >= b.bottom && y <= b.top)
    }

    fn line_plan(&self, gradient: &Gradient, size: f64, left: f64, center: f64, len: usize) -> Option<LinePlan> {
        if self.bounds.is_some() || len < 8 || !size.is_normal() || size <= 0.0 {
            return None;
        }
        let [a, b, c, d, e, f] = self.back.0;
        let [sx, sy] = gradient.start;
        let [wx, wy] = gradient.way;
        let last_x = left + len as f64;
        if ![a, b, c, d, e, f, sx, sy, wx, wy, left, center, last_x].into_iter().all(f64::is_finite) {
            return None;
        }
        let max_x = left.abs().max(last_x.abs());
        let max_px = a.abs() * max_x + (c * center).abs() + e.abs();
        let max_py = b.abs() * max_x + (d * center).abs() + f.abs();
        if !(max_px + sx.abs()).is_finite() || !(max_py + sy.abs()).is_finite() {
            return None;
        }
        if (a == 0.0 || wx == 0.0) && (b == 0.0 || wy == 0.0) {
            return Some(LinePlan::Const(gradient.line(self.back.apply([left, center]), size)));
        }
        let p0 = self.back.apply([left, center]);
        let dot0 = (p0[0] - sx) * wx + (p0[1] - sy) * wy;
        let ddot = a * wx + b * wy;
        let scale = 255.0 / size;
        let pos0 = dot0 * scale + 0.5;
        let step = ddot * scale;
        let pos_end = pos0 + (len - 1) as f64 * step;
        let mag = ((max_px + sx.abs()) * wx.abs() + (max_py + sy.abs()) * wy.abs()) * scale;
        let err_pos = 32.0 * f64::EPSILON * mag.max(256.0);
        if ![pos0, step, pos_end, scale, err_pos].into_iter().all(f64::is_finite)
            || pos0.abs().max(pos_end.abs()) + err_pos >= 1e7
            || err_pos >= 1e-4
        {
            return None;
        }
        let margin_f = err_pos * FIXED_SCALE + len as f64 + 2.0;
        if !(margin_f < (1u32 << 30) as f64) {
            return None;
        }
        let margin = margin_f.ceil() as u32;
        let limit = u32::MAX - margin;
        let err_q = margin as i64;
        let acc = (pos0 * FIXED_SCALE) as i64;
        let inc = (step * FIXED_SCALE) as i64;
        let acc_end = acc.checked_add(((len - 1) as i64).checked_mul(inc)?)?;
        let low = HALF_FIXED + err_q;
        let high = MAX_FIXED - err_q;
        if acc >= low && acc <= high && acc_end >= low && acc_end <= high {
            return Some(LinePlan::InUnit { acc, inc, margin, limit });
        }
        Some(LinePlan::Full {
            acc,
            inc,
            margin,
            limit,
            low,
            high,
            under: HALF_FIXED - err_q,
            over: MAX_FIXED + err_q,
        })
    }

    #[inline(never)]
    fn visit_line<T>(
        &self,
        gradient: &Gradient,
        size: f64,
        left: f64,
        center: f64,
        out: &mut [T],
        mut one: impl FnMut(&mut T, usize),
        mut all: impl FnMut(&mut [T], usize),
    ) -> bool {
        let len = out.len();
        let Some(plan) = self.line_plan(gradient, size, left, center, len) else {
            return false;
        };
        match plan {
            LinePlan::Const(idx) => all(out, idx),
            LinePlan::InUnit { mut acc, inc, margin, limit } => {
                for (i, slot) in out.iter_mut().enumerate() {
                    let frac = acc as u32;
                    let idx = if frac > margin && frac < limit {
                        (acc >> 32) as usize
                    } else {
                        gradient.line(self.back.apply([left + i as f64, center]), size)
                    };
                    one(slot, idx);
                    acc = acc.wrapping_add(inc);
                }
            }
            LinePlan::Full { mut acc, inc, margin, limit, low, high, under, over } => {
                let below = if gradient.extend[0] { 0 } else { BACKGROUND };
                let above = if gradient.extend[1] { 255 } else { BACKGROUND };
                for (i, slot) in out.iter_mut().enumerate() {
                    let frac = acc as u32;
                    let idx = if acc >= low && acc <= high && frac > margin && frac < limit {
                        (acc >> 32) as usize
                    } else if acc < under {
                        below
                    } else if acc > over {
                        above
                    } else {
                        gradient.line(self.back.apply([left + i as f64, center]), size)
                    };
                    one(slot, idx);
                    acc = acc.wrapping_add(inc);
                }
            }
        }
        true
    }
}

impl Brush for Shading<'_> {
    fn row(&self, x: usize, y: usize, colors: &mut [Color], budget: &mut Budget<'_>) {
        let left = x as f64 + 0.5;
        let center = y as f64 + 0.5;
        match &self.kind {
            Kind::Plain { place, domain, source, row } => {
                let place = |i: usize| {
                    let point = self.back.apply([left + i as f64, center]);
                    let [u, v] = place.apply(point);
                    let inside = u >= domain[0] && u <= domain[1] && v >= domain[2] && v <= domain[3];
                    (self.contains(point), inside, [u, v])
                };
                if let (Some(row), Some(function), true) = (row, &source.function, colors.len() >= LEAST_ROW) {
                    let row = &mut *row.borrow_mut();
                    for (part, pixels) in colors.chunks_mut(LANES).enumerate() {
                        let places: [_; LANES] = std::array::from_fn(|i| place(part * LANES + i));
                        function.prepare(row, &[places.map(|(.., [u, _])| u), places.map(|(.., [_, v])| v)]);
                        for (i, (pixel, (seen, inside, _))) in pixels.iter_mut().zip(places).enumerate() {
                            *pixel = if !seen {
                                [0.; 4]
                            } else if inside {
                                let mut output = [0.; 32];
                                source.space.color(function.take(row, i, &mut output, budget), budget)
                            } else {
                                self.clear
                            };
                        }
                    }
                    return;
                }
                for (i, pixel) in colors.iter_mut().enumerate() {
                    let (seen, inside, point) = place(i);
                    *pixel = if !seen {
                        [0.; 4]
                    } else if inside {
                        source.color(&point, budget)
                    } else {
                        self.clear
                    };
                }
            }
            Kind::Line(gradient, size) => {
                if colors.len() >= 8
                    && *size > 0.0
                    && self.visit_line(
                        gradient,
                        *size,
                        left,
                        center,
                        colors,
                        |slot, idx| *slot = gradient.colors[idx],
                        |row, idx| row.fill(gradient.colors[idx]),
                    )
                {
                    return;
                }
                for (i, pixel) in colors.iter_mut().enumerate() {
                    let point = self.back.apply([left + i as f64, center]);
                    *pixel = if !self.contains(point) {
                        [0.; 4]
                    } else if *size > 0.0 {
                        gradient.colors[gradient.line(point, *size)]
                    } else {
                        self.clear
                    };
                }
            }
            Kind::Rings(gradient, rings) => {
                for (i, pixel) in colors.iter_mut().enumerate() {
                    let point = self.back.apply([left + i as f64, center]);
                    *pixel = if self.contains(point) { gradient.colors[gradient.rings(point, rings)] } else { [0.; 4] };
                }
            }
            Kind::Mesh(sheet) => {
                sheet.row(x, y, colors, self.clear);
                if self.bounds.is_some() {
                    for (i, pixel) in colors.iter_mut().enumerate() {
                        if !self.contains(self.back.apply([left + i as f64, center])) {
                            *pixel = [0.; 4];
                        }
                    }
                }
            }
        }
    }

    fn opaque_row(&self, x: usize, y: usize, out: &mut [[u8; 4]]) -> bool {
        if self.bounds.is_some() {
            return false;
        }
        let left = x as f64 + 0.5;
        let center = y as f64 + 0.5;
        match &self.kind {
            Kind::Line(gradient, size) if *size > 0.0 => {
                if out.len() < 8
                    || !self.visit_line(
                        gradient,
                        *size,
                        left,
                        center,
                        out,
                        |slot, idx| {
                            let value = gradient.pixels[idx];
                            if value[3] == 255 {
                                *slot = value;
                            }
                        },
                        |row, idx| {
                            let value = gradient.pixels[idx];
                            if value[3] == 255 {
                                row.fill(value);
                            }
                        },
                    )
                {
                    for (i, pixel) in out.iter_mut().enumerate() {
                        let point = self.back.apply([left + i as f64, center]);
                        let value = gradient.pixels[gradient.line(point, *size)];
                        if value[3] == 255 {
                            *pixel = value;
                        }
                    }
                }
            }
            Kind::Rings(gradient, rings) => {
                for (i, pixel) in out.iter_mut().enumerate() {
                    let point = self.back.apply([left + i as f64, center]);
                    let value = gradient.pixels[gradient.rings(point, rings)];
                    if value[3] == 255 {
                        *pixel = value;
                    }
                }
            }
            _ => return false,
        }
        true
    }
}
