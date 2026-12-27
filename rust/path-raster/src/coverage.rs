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
        Rows { coverage: self, repeated: 0..0 }
    }
}

#[derive(Debug)]
pub struct Rows<'a, const LINES: usize> {
    coverage: &'a mut Coverage<LINES>,
    repeated: std::ops::Range<usize>,
}

impl<const LINES: usize> Rows<'_, LINES> {
    pub fn next_row(&mut self) -> Option<Row<'_>> {
        let Coverage { chains, tracks, sheet } = &mut *self.coverage;
        if let Some(row) = self.repeated.next() {
            return Some(sheet.row(row));
        }
        loop {
            let row = tracks.next_row(chains)?;
            let repeated = tracks.repeated_rows(chains);
            if sheet.fill(tracks, chains, row) {
                self.repeated = repeated;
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

    #[test]
    fn a_dense_band_keeps_no_column_per_diamond() {
        let mut shape = Contours::new();
        for i in 0..4096 {
            let x = f64::from(i) / 32.0;
            shape.push([[x, 0.5], [x + 1.0 / 64.0, 0.0], [x + 1.0 / 32.0, 0.5], [x + 1.0 / 64.0, 1.0]]);
        }
        let mut raster = Coverage::<16>::new(128, 1);
        for rule in [Rule::EvenOdd, Rule::NonZero] {
            assert_eq!(raster.take(&shape, rule), 16384);
            let mut rows = raster.rows();
            let row = rows.next_row().unwrap();
            assert_eq!(row.columns(), 0..128);
            assert_eq!(row.covers[..128], [0.5; 128]);
            assert!(rows.next_row().is_none());
            assert_eq!(raster.tracks.kept(), raster.tracks.tracks.capacity());
        }
    }

    #[test]
    fn streamed_crossings_match_cached_crossings_across_turns_and_rows() {
        let mut shape = Contours::new();
        shape.push([[1.5, 0.0], [2.0, 4.0], [3.0, 1.5]]);
        for i in 0..2304 {
            let x = 8.0 + f64::from(i) / 32.0;
            let y = 1.0 + f64::from(i % 4) / 8.0;
            let mut piece = [[x, y], [x + 1.0, y + 0.25], [x + 0.5, y + 0.5], [x, y + 1.5], [x - 0.5, y + 0.75]];
            if i % 2 == 0 {
                piece.reverse();
            }
            shape.push(piece);
        }
        let mut dense = Coverage::<16>::new(128, 4);
        let mut sparse = Coverage::<16>::new(2048, 4);
        for rule in [Rule::NonZero, Rule::EvenOdd] {
            assert_eq!(dense.take(&shape, rule), sparse.take(&shape, rule));
            let mut left = dense.rows();
            let mut right = sparse.rows();
            while let Some(a) = left.next_row() {
                let b = right.next_row().unwrap();
                assert_eq!((a.row, a.columns()), (b.row, b.columns()));
                assert!(a.parts().eq(b.parts()));
            }
            assert!(right.next_row().is_none());
            assert!(dense.tracks.kept() < sparse.tracks.kept());
        }
    }
}
