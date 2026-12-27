use crate::{Frame, ModeAnchor, Rows, larger, smaller};
use std::ops::Range;

/// The rows as they were before the mode changed.
#[derive(Clone, Debug)]
pub struct ModeSwitch {
    tops: Vec<f64>,
    heights: Vec<f64>,
    document_offset: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Landing {
    /// Key and screen offset of the anchored row.
    pub position: Option<(i64, f64)>,
    pub top: f64,
    /// The part of the list to build.
    pub build: Range<f64>,
}

impl ModeSwitch {
    pub fn new(rows: &Rows, document_offset: f64) -> Self {
        Self { tops: rows.offsets.clone(), heights: rows.heights.clone(), document_offset }
    }

    pub fn landing(&self, rows: &Rows, keys: &[Option<i64>], anchor: Option<ModeAnchor>, frame: &Frame) -> Landing {
        let mut position = None;
        let mut top = self.document_offset + frame.top_inset;
        let mut before = self.tops.iter().zip(&self.heights);
        let mut pivot = before.position(|(top, height)| top + height > self.document_offset).unwrap_or(0);
        if let Some(anchor) = anchor
            && let Some((index, row_top)) = rows.place(anchor.id)
            && let Some(key) = keys.get(index).copied().flatten()
        {
            let screen_top = anchor.top(rows.heights[index]);
            position = Some((key, screen_top));
            top = rows.scroll_offset(row_top, screen_top, frame);
            pivot = index;
        }
        let build = self.moved(rows, pivot, top - frame.top_inset, frame.height).unwrap_or(top..top + frame.height);
        Landing { position, top, build }
    }

    /// The span of the rows that are on screen before or after the move.
    fn moved(&self, rows: &Rows, pivot: usize, new_offset: f64, height: f64) -> Option<Range<f64>> {
        let count = self.tops.len().min(rows.len()).min(rows.offsets.len());
        // Tops left over from rows that are gone have no height.
        if pivot >= count.min(self.heights.len()) {
            return None;
        }
        let old_pivot = self.tops[pivot] - self.document_offset;
        let new_pivot = rows.offsets[pivot] - new_offset;
        let above = old_pivot - new_pivot;
        let below = old_pivot + self.heights[pivot] - new_pivot - rows.heights[pivot];
        let (mut lower, mut upper) = (f64::MAX, -f64::MAX);
        for index in 0..count {
            let new_top = rows.offsets[index] - new_offset;
            let new_height = rows.heights[index];
            let start_top =
                if index == pivot { old_pivot } else { new_top + if index < pivot { above } else { below } };
            let start_height = if index == pivot { self.heights[index] } else { new_height };
            if smaller(start_top, new_top) < height && larger(start_top + start_height, new_top + new_height) > 0.0 {
                lower = smaller(lower, rows.offsets[index]);
                upper = larger(upper, rows.offsets[index] + new_height);
            }
        }
        (lower <= upper).then_some(lower..upper)
    }
}
