#![forbid(unsafe_code)]

mod geometry;
mod glyph;
mod paint;
mod style;

pub use geometry::Rect;
pub use style::{Backdrop, Style};

use geometry::Canvas;
use paint::{Fill, Radial, Tint};

pub const COLOR_STOPS: usize = 17;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ellipse {
    pub center: [f64; 2],
    pub radii: [f64; 2],
}

#[derive(Clone, Debug, PartialEq)]
pub struct Gradient {
    pub ellipse: Ellipse,
    pub clip: Rect,
    pub colors: [[f64; 3]; COLOR_STOPS],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Glyph<'a> {
    pub width: usize,
    pub height: usize,
    pub alpha: &'a [u8],
}

#[derive(Clone, Debug, PartialEq)]
pub struct Pattern<'a> {
    pub ellipse: Ellipse,
    pub clip: Rect,
    pub color: [f64; 3],
    pub color_alpha: f64,
    pub glyph: Glyph<'a>,
    pub glyph_alpha: f64,
    pub frames: &'a [Rect],
}

#[derive(Clone, Debug, PartialEq)]
pub struct Background<'a> {
    pub width: f64,
    pub height: f64,
    pub scale: f64,
    pub corner_radius: f64,
    pub fill: Option<[f64; 3]>,
    pub gradient: Option<Gradient>,
    pub pattern: Option<Pattern<'a>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Pixels {
    pub width: usize,
    pub height: usize,
    pub bytes_per_row: usize,
    pub bgra: Vec<u8>,
}

impl Background<'_> {
    pub fn render_into(&self, bgra: &mut [u8]) -> Option<(usize, usize, usize)> {
        let canvas = Canvas::new(self)?;
        let bytes_per_row = canvas.width.checked_mul(4)?.checked_next_multiple_of(64)?;
        let needed = bytes_per_row.checked_mul(canvas.height)?;
        if bgra.len() != needed {
            return None;
        }
        let fill = self.fill.map(|color| Fill::new(color, &canvas));
        let radial = self.gradient.as_ref().map(|gradient| Radial::new(gradient, &canvas));
        paint::background(bgra, bytes_per_row, &canvas, fill.as_ref(), radial.as_ref());
        if let Some(pattern) = &self.pattern {
            glyph::pattern(bgra, bytes_per_row, &canvas, pattern, &Tint::new(pattern, &canvas));
        }
        Some((canvas.width, canvas.height, bytes_per_row))
    }

    pub fn render(&self) -> Option<Pixels> {
        let canvas = Canvas::new(self)?;
        let bytes_per_row = canvas.width.checked_mul(4)?.checked_next_multiple_of(64)?;
        let mut bgra = vec![0; bytes_per_row.checked_mul(canvas.height)?];
        let (width, height, bytes_per_row) = self.render_into(&mut bgra)?;
        Some(Pixels { width, height, bytes_per_row, bgra })
    }
}
