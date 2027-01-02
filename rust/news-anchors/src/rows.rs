use crate::{larger, smaller};
use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};
use std::sync::OnceLock;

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

/// Multiply-fold hasher for the row ids; the index lives and dies with one `Rows`.
#[derive(Clone, Debug, Default)]
pub(crate) struct IdHasher(u64);

impl Hasher for IdHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.0 = (self.0.rotate_left(8) ^ u64::from(byte)).wrapping_mul(0x517c_c1b7_2722_0a95);
        }
    }

    #[inline]
    fn write_u64(&mut self, value: u64) {
        self.0 = (self.0.rotate_left(5) ^ value).wrapping_mul(0x517c_c1b7_2722_0a95);
    }

    #[inline]
    fn finish(&self) -> u64 {
        self.0 ^ (self.0 >> 32)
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
    first_lookup: OnceLock<(u64, Option<usize>)>,
    indices: OnceLock<HashMap<u64, usize, BuildHasherDefault<IdHasher>>>,
}

impl Rows {
    /// `None` when there is not one height for every id.
    pub fn new(ids: Vec<u64>, heights: Vec<f64>, offsets: Vec<f64>, total_height: f64) -> Option<Self> {
        if ids.len() != heights.len() {
            return None;
        }
        Some(Self { ids, heights, offsets, total_height, ..Self::default() })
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

    fn index(&self, id: u64) -> Option<usize> {
        let &(first, index) = self.first_lookup.get_or_init(|| (id, self.ids.iter().rposition(|&item| item == id)));
        if id == first {
            return index;
        }
        if self.ids.len() <= 16 {
            return self.ids.iter().rposition(|&item| item == id);
        }
        let indices = self.indices.get_or_init(|| self.ids.iter().enumerate().map(|(i, &id)| (id, i)).collect());
        indices.get(&id).copied()
    }

    pub(crate) fn place(&self, id: u64) -> Option<(usize, f64)> {
        let index = self.index(id)?;
        self.offsets.get(index).map(|&top| (index, top))
    }

    pub(crate) fn first_row_below(&self, line: f64) -> Option<usize> {
        const BLOCK: usize = 16;
        let count = self.offsets.len().min(self.heights.len());
        let find = |start: usize, end: usize| {
            let mut rows = self.offsets[start..end].iter().zip(&self.heights[start..end]);
            rows.position(|(top, height)| top + height > line).map(|i| start + i)
        };
        let first = find(0, count.min(BLOCK));
        if first.is_some() || count <= BLOCK {
            return first;
        }
        let (tops, _) = self.offsets[BLOCK..].as_chunks::<BLOCK>();
        let (heights, _) = self.heights[BLOCK..].as_chunks::<BLOCK>();
        let mut start = BLOCK;
        for (tops, heights) in tops.iter().zip(heights) {
            if tops.iter().zip(heights).fold(false, |found, (top, height)| found | (top + height > line)) {
                break;
            }
            start += BLOCK;
        }
        find(start, count)
    }

    pub(crate) fn scroll_offset(&self, top: f64, screen_top: f64, frame: &Frame) -> f64 {
        let limit = larger(0.0, frame.top_inset + self.total_height + frame.bottom_inset - frame.height);
        smaller(larger(0.0, top - screen_top + frame.top_inset), limit)
    }
}

#[test]
fn first_row_below_keeps_the_first_crossing_in_placed_order() {
    for count in [0, 1, 15, 16, 17, 31, 32, 33, 64, 71] {
        let ids = (0..count as u64).collect();
        let mut rows = Rows::new(ids, vec![0.0; count], vec![10.0; count + 1], 0.0).unwrap();
        for index in (0..count).rev() {
            rows.heights[index] = if index % 2 == 0 { 0.25 } else { f64::INFINITY };
            assert_eq!(rows.first_row_below(10.0), Some(index));
            rows.offsets[index] = f64::NAN;
            assert_eq!(rows.first_row_below(10.0), (index + 1 < count).then_some(index + 1));
            rows.offsets[index] = 10.0;
        }
        assert_eq!(rows.first_row_below(f64::NAN), None);
        assert_eq!(rows.first_row_below(f64::INFINITY), None);
    }
}

#[test]
fn first_row_below_ignores_unplaced_rows_and_does_not_assume_sorted_bottoms() {
    let ids = (0..80).collect();
    let mut heights = vec![0.0; 80];
    heights[39] = 2.0;
    heights[72] = 50.0;
    let mut offsets = vec![5.0; 72];
    offsets[30] = f64::NAN;
    offsets[48] = 6.0;
    let rows = Rows::new(ids, heights, offsets, 0.0).unwrap();
    assert_eq!(rows.first_row_below(6.0), Some(39));
    assert_eq!(rows.first_row_below(7.0), None);
}
