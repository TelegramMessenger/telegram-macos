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
const HIGHEST: usize = 1 << 25;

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

#[cfg(test)]
mod tests {
    use super::{Coverage, Rule};
    use crate::path::Contours;

    #[test]
    fn a_tall_shape_needs_no_more_memory_than_a_low_one() {
        let sizes = [2.0, 65536.0].map(|bottom| {
            let mut coverage = Coverage::<64>::new(2, 1 << 16);
            let mut shape = Contours::new();
            shape.push([[0.0, 0.0], [1.0, 0.0], [1.0, bottom], [0.0, bottom]]);
            coverage.take(&shape, Rule::NonZero);
            let mut count = 0;
            let mut rows = coverage.rows();
            while rows.next_row().is_some() {
                count += 1;
            }
            assert_eq!(count, bottom as usize);
            [coverage.chains.kept(), coverage.tracks.kept()]
        });
        assert_eq!(sizes[0], sizes[1]);
    }
}
