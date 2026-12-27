use crate::{larger, smaller};
use std::collections::HashMap;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    pub height: f64,
    pub top_inset: f64,
    pub bottom_inset: f64,
}

impl Frame {
    pub fn reading_line(&self) -> f64 {
        self.top_inset + larger(0.0, self.height - self.top_inset) / 3.0
    }
}

/// The rows of the list as they stand: what `NewsListRows` answers from, given by the caller.
/// `offsets` may be shorter than `ids` while the list is not placed yet.
#[derive(Clone, Debug, Default)]
pub struct Rows {
    pub(crate) ids: Vec<u64>,
    pub(crate) heights: Vec<f64>,
    pub(crate) offsets: Vec<f64>,
    total_height: f64,
    indices: HashMap<u64, usize>,
}

impl Rows {
    /// `None` when there is not one height for every id.
    pub fn new(ids: Vec<u64>, heights: Vec<f64>, offsets: Vec<f64>, total_height: f64) -> Option<Self> {
        if ids.len() != heights.len() {
            return None;
        }
        let indices = ids.iter().enumerate().map(|(index, &id)| (id, index)).collect();
        Some(Self { ids, heights, offsets, total_height, indices })
    }

    pub fn len(&self) -> usize {
        self.ids.len()
    }

    pub fn is_empty(&self) -> bool {
        self.ids.is_empty()
    }

    pub fn id(&self, index: usize) -> u64 {
        self.ids[index]
    }

    pub(crate) fn is_placed(&self) -> bool {
        self.offsets.len() == self.ids.len()
    }

    pub(crate) fn height_of(&self, id: u64) -> Option<f64> {
        self.indices.get(&id).map(|&index| self.heights[index])
    }

    pub(crate) fn place(&self, id: u64) -> Option<(usize, f64)> {
        let &index = self.indices.get(&id)?;
        self.offsets.get(index).map(|&top| (index, top))
    }

    pub(crate) fn first_row_below(&self, line: f64) -> Option<usize> {
        let mut rows = self.offsets.iter().zip(&self.heights);
        rows.position(|(top, height)| top + height > line)
    }

    pub(crate) fn scroll_offset(&self, top: f64, screen_top: f64, frame: &Frame) -> f64 {
        let limit = larger(0.0, frame.top_inset + self.total_height + frame.bottom_inset - frame.height);
        smaller(larger(0.0, top - screen_top + frame.top_inset), limit)
    }
}
