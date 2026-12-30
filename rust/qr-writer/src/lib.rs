#![forbid(unsafe_code)]

mod background;
mod blocks;
mod colors;
mod penalty;
mod squares;
mod text;
mod version;

pub use background::{mesh_background, mesh_points};
pub use colors::{Palette, Rgb, blend, ink, oklab, pastel, swatch};
use squares::Canvas;
use version::Version;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Correction {
    Low,
    Medium,
    Quartile,
    High,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Code {
    size: usize,
    words: usize,
    rows: Vec<u64>,
}

impl Code {
    pub fn new(text: &str, correction: Correction) -> Option<Code> {
        if text.len() > text::LONGEST * 3 {
            None
        } else if text.is_ascii() {
            Code::from_bytes(text.as_bytes(), correction)
        } else {
            Code::from_bytes(&text::latin(text)?, correction)
        }
    }

    pub fn from_bytes(bytes: &[u8], correction: Correction) -> Option<Code> {
        let (version, codewords) = text::codewords(bytes, correction)?;
        Some(match version.size() / 64 {
            0 => Code::draw::<1>(version, &codewords, correction),
            1 => Code::draw::<2>(version, &codewords, correction),
            _ => Code::draw::<3>(version, &codewords, correction),
        })
    }

    pub fn size(&self) -> usize {
        self.size
    }

    pub fn is_dark(&self, x: usize, y: usize) -> bool {
        x < self.size && y < self.size && self.rows[y * self.words + x / 64] >> (x % 64) & 1 == 1
    }

    fn draw<const W: usize>(version: Version, codewords: &[u8], correction: Correction) -> Code {
        let canvas = Canvas::<W>::new(version, codewords);
        let marks = squares::format_marks(version.size(), correction);
        let mask = penalty::best_mask(&canvas, &marks);
        Code { size: version.size(), words: W, rows: canvas.masked_rows(mask, &marks[mask]) }
    }
}
