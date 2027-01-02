mod accent;
mod drawing;
mod enclosed;
mod fraction;
mod line;
mod nodes;
mod operator;
mod radical;
mod table;
mod tall;
mod text;

#[cfg(test)]
mod tests;

use std::cell::Cell;
use std::collections::BTreeMap;
use std::ops::Range;

use crate::font::{Constant, Font};
use crate::formula::{Formula, LineStyle};
use crate::numbers::{Bounds, Point, most};
use crate::reader::{Error, ErrorCode, MAXIMUM_ATOMS, MAXIMUM_BYTES, read};
use line::Line;
use nodes::{Id, Nodes};

pub const MAXIMUM_SIDE: f64 = 8192.0;
pub const MAXIMUM_AREA: f64 = 4096.0 * 1024.0;
const MAXIMUM_NODES: usize = 1 << 21;
const SMALLEST_SIZE: f64 = 6.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    Display,
    Text,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Letter {
    pub glyph: u16,
    pub advance: u16,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Piece {
    pub glyph: u16,
    pub up: f32,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Shape {
    Sign { pieces: Range<u32>, size: f64, stretch: f64, at: Point },
    Text { text: Range<u32>, letters: Range<u32>, size: f64, at: Point },
    Line { from: Point, to: Point, thickness: f64, has_round_ends: bool },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TextPlace {
    pub list: Point,
    pub in_list: Point,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TextSize {
    pub advance: f64,
    pub bounds: Bounds,
}

#[derive(Clone, Debug, PartialEq)]
pub struct ForeignText {
    pub text: Range<u32>,
    pub size: f64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Drawing {
    pub width: f64,
    pub ascent: f64,
    pub descent: f64,
    pub canvas: [f64; 2],
    pub shapes: Vec<Shape>,
    pub text_places: Vec<TextPlace>,
}

#[derive(Clone, Debug, Default)]
pub struct Layout {
    pub drawing: Option<Drawing>,
    pub letters: Vec<Letter>,
    pub pieces: Vec<Piece>,
    pub text: String,
    pub foreign: Vec<ForeignText>,
}

pub fn render(latex: &str, font: &Font, size: f64, mode: Mode, sizes: &[TextSize]) -> Result<Layout, Error> {
    match read(latex) {
        Ok(formula) => Ok(lay_out(formula, font, size, mode, sizes)),
        Err(error) if error.code == ErrorCode::TooComplex => Ok(Layout::default()),
        Err(error) => Err(error),
    }
}

pub fn lay_out(formula: Formula, font: &Font, size: f64, mode: Mode, sizes: &[TextSize]) -> Layout {
    let mut sizes = sizes.iter().copied();
    lay_out_measured(formula, font, size, mode, &mut |_, _| sizes.next())
}

pub fn lay_out_measured(
    formula: Formula,
    font: &Font,
    size: f64,
    mode: Mode,
    measure: &mut dyn FnMut(&str, f64) -> Option<TextSize>,
) -> Layout {
    if !size.is_finite() || size <= 0.0 || formula.atoms.len() > MAXIMUM_ATOMS {
        return Layout::default();
    }
    let root = formula.root;
    let mut typesetter = Typesetter::new(formula, font, measure);
    let style = match mode {
        Mode::Display => LineStyle::Display,
        Mode::Text => LineStyle::Text,
    };
    let line = Line { size, nominal: size, style, is_final: true };
    typesetter.em = size;
    let root = typesetter.line(root, line);
    typesetter.formula.atoms = Vec::new();
    let drawing = root.and_then(|root| typesetter.draw(root));
    let Typesetter { formula, letters, pieces, foreign, .. } = typesetter;
    match drawing {
        None if foreign.is_empty() => Layout::default(),
        _ => Layout { drawing, letters, pieces, text: formula.text, foreign },
    }
}

struct Typesetter<'a> {
    formula: Formula,
    font: &'a Font,
    measure: &'a mut dyn FnMut(&str, f64) -> Option<TextSize>,
    em: f64,
    nodes: Nodes,
    degrees: BTreeMap<usize, Option<Id>>,
    letters: Vec<Letter>,
    pieces: Vec<Piece>,
    foreign: Vec<ForeignText>,
    middles: Vec<(Id, char)>,
    ink: Cell<[f64; 4]>,
}

impl<'a> Typesetter<'a> {
    fn new(formula: Formula, font: &'a Font, measure: &'a mut dyn FnMut(&str, f64) -> Option<TextSize>) -> Self {
        let count = formula.atoms.len();
        Self {
            formula,
            font,
            measure,
            nodes: Nodes::with_capacity(count + count / 2 + 2),
            degrees: BTreeMap::new(),
            letters: Vec::with_capacity(count),
            pieces: Vec::new(),
            foreign: Vec::new(),
            em: 0.0,
            middles: Vec::new(),
            ink: Cell::new([0.0; 4]),
        }
    }

    fn is_full(&self) -> bool {
        self.nodes.len() > MAXIMUM_NODES || self.pieces.len() > MAXIMUM_NODES || self.formula.text.len() > MAXIMUM_BYTES
    }

    fn points(&self, units: f64, size: f64) -> f64 {
        units * size / self.font.units_per_em
    }

    fn units(&self, constant: Constant, size: f64) -> f64 {
        self.points(self.font.constant(constant).into(), size)
    }

    fn italic_correction(&self, glyph: u16, size: f64) -> f64 {
        self.points(self.font.glyph(glyph).italic.into(), size)
    }

    fn metrics(&self, glyph: u16, size: f64) -> (f64, Bounds) {
        let unit = size / self.font.units_per_em;
        let glyph = self.font.glyph(glyph);
        let bounds = if self.font.has_control_boxes {
            glyph.bounds.scaled_by_edges(unit).scaled(1.0)
        } else {
            glyph.bounds.scaled(unit)
        };
        (f64::from(glyph.advance) * unit, bounds)
    }

    fn scaled(&self, size: f64, style: LineStyle) -> f64 {
        let size = match style {
            LineStyle::Display | LineStyle::Text => size,
            LineStyle::Script => size * self.font.script_scale,
            LineStyle::ScriptOfScript => size * self.font.script_of_script_scale,
        };
        most(size, SMALLEST_SIZE)
    }

    fn style_size(&self, line: Line) -> f64 {
        self.scaled(line.size, line.style)
    }
}
