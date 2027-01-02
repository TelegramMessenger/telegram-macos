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
    shading: Shading<'a>,
    bill: Bill,
}

impl<'a> Known<'a> {
    fn is_for(&self, values: &Dict<'a>, resources: &Dict<'a>) -> bool {
        Rc::ptr_eq(&self.values.0, &values.0) && Rc::ptr_eq(&self.resources.0, &resources.0)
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
    ) -> Option<Self> {
        let values = file.dictionary(object)?;
        if let Some(back) = matrix.inverse()
            && let Some(known) = file.gradients.0.iter().find(|known| known.is_for(&values, resources))
            && file.budget.repeat(&known.bill)
        {
            return known.shading.gradient().map(|shading| Self { back, ..shading });
        }
        let (shading, bill) =
            Budget::record(file, |file| Self::build(object, &values, resources, file, matrix, [width, height]));
        let shading = shading?;
        if let Some(copy) = shading.gradient()
            && let Some(bill) = bill.filter(Bill::is_small)
        {
            file.gradients.insert(Known { values, resources: resources.clone(), shading: copy, bill });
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
    ) -> Option<Self> {
        let space = ColorSpace::read(values.get("ColorSpace"), resources, file)?;
        if space.components() == 0 {
            return None;
        }
        let function = values.get("Function").and_then(|value| Function::read(Some(value), file));
        let clear = file.numbers(values.get("Background")).map_or([0.; 4], |v| space.color(&v, &mut file.budget));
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
                Kind::Mesh(mesh.paint(matrix, width, height, clear, &mut file.budget)?)
            }
            _ => return None,
        };
        Some(Self { bounds, back: back?, clear, kind })
    }

    fn contains(&self, [x, y]: Point) -> bool {
        self.bounds.is_none_or(|b| x >= b.left && x <= b.right && y >= b.bottom && y <= b.top)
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
                for (i, pixel) in out.iter_mut().enumerate() {
                    let point = self.back.apply([left + i as f64, center]);
                    let value = gradient.pixels[gradient.line(point, *size)];
                    if value[3] == 255 {
                        *pixel = value;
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
