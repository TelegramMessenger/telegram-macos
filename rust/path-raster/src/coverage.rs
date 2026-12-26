mod chains;
mod row;
mod sheet;
mod sorter;
mod tracks;
mod wave;

use crate::path::Contours;
use chains::Chains;
use sheet::Sheet;
use tracks::Tracks;

pub use row::{Part, Row};

const WIDEST: usize = 1 << 25;
const HIGHEST: usize = 1 << 24;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Rule {
    #[default]
    NonZero,
    EvenOdd,
}

#[derive(Clone, Debug)]
pub struct Coverage<const LINES: usize> {
    chains: Chains<LINES>,
    tracks: Tracks<LINES>,
    sheet: Sheet<LINES>,
}

impl<const LINES: usize> Coverage<LINES> {
    pub fn new(width: usize, height: usize) -> Self {
        const { assert!(LINES.is_power_of_two() && LINES <= 64) };
        let (width, height) = if width > WIDEST { (0, 0) } else { (width, height.min(HIGHEST)) };
        Self { chains: Chains::new(height), tracks: Tracks::new(width), sheet: Sheet::new(width) }
    }

    pub fn take(&mut self, contours: &Contours, rule: Rule) -> usize {
        self.sheet.set_rule(rule);
        self.chains.take(contours)
    }

    pub fn rows(&mut self) -> Rows<'_, LINES> {
        self.tracks.start();
        Rows { coverage: self }
    }
}

#[derive(Debug)]
pub struct Rows<'a, const LINES: usize> {
    coverage: &'a mut Coverage<LINES>,
}

impl<const LINES: usize> Rows<'_, LINES> {
    pub fn next_row(&mut self) -> Option<Row<'_>> {
        let Coverage { chains, tracks, sheet } = &mut *self.coverage;
        loop {
            let row = tracks.next_row(chains)?;
            if sheet.fill(tracks) {
                return Some(sheet.row(row));
            }
        }
    }
}
