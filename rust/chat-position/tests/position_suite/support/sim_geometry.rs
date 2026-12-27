use std::collections::HashMap;
use std::ops::Range;

use telegram_chat_position::*;

#[derive(Clone)]
pub struct SimGeometrySnapshot {
    pub tops: Vec<Px>,
    pub positions: HashMap<RowKey, usize>,
    pub rows: Vec<RowSpec>,
}

impl SimGeometrySnapshot {
    pub fn frame_of(&self, key: RowKey) -> Option<(Px, Px)> {
        self.positions.get(&key).map(|&i| (self.tops[i], self.rows[i].height_px()))
    }
}

#[derive(Clone, Default)]
pub struct SimGeometry {
    pub rows: Vec<RowSpec>,
    tops: Vec<Px>,
    positions: HashMap<RowKey, usize>,
    dirty: bool,
}

impl SimGeometry {
    pub fn new() -> Self {
        Self { rows: Vec::new(), tops: vec![0], positions: HashMap::new(), dirty: false }
    }

    fn ensure_layout(&mut self) {
        if !self.dirty {
            return;
        }
        self.tops.clear();
        self.tops.resize(self.rows.len() + 1, 0);
        self.positions.clear();
        self.positions.reserve(self.rows.len());
        for (i, r) in self.rows.iter().enumerate() {
            self.tops[i + 1] = self.tops[i] + r.height_px();
            self.positions.insert(r.key, i);
        }
        self.dirty = false;
    }

    pub fn count(&self) -> usize {
        self.rows.len()
    }

    pub fn total_px(&mut self) -> Px {
        self.ensure_layout();
        self.tops[self.rows.len()]
    }

    pub fn keys(&self) -> Vec<RowKey> {
        self.rows.iter().map(|r| r.key).collect()
    }

    pub fn index_of(&mut self, key: RowKey) -> Option<usize> {
        self.ensure_layout();
        self.positions.get(&key).copied()
    }

    pub fn contains(&mut self, key: RowKey) -> bool {
        self.index_of(key).is_some()
    }

    pub fn row(&self, index: usize) -> RowSpec {
        self.rows[index]
    }

    pub fn row_of(&mut self, key: RowKey) -> Option<RowSpec> {
        self.index_of(key).map(|i| self.rows[i])
    }

    pub fn top_px_idx(&mut self, index: usize) -> Px {
        self.ensure_layout();
        self.tops[index]
    }

    pub fn top_px_of(&mut self, key: RowKey) -> Option<Px> {
        let i = self.index_of(key)?;
        Some(self.tops[i])
    }

    pub fn bottom_px_idx(&mut self, index: usize) -> Px {
        self.ensure_layout();
        self.tops[index + 1]
    }

    pub fn indices_overlapping(&mut self, low: f64, high: f64) -> Range<usize> {
        self.ensure_layout();
        if self.rows.is_empty() || !(high > low) {
            return 0..0;
        }
        let mut lo = 0usize;
        let mut hi = self.rows.len();
        while lo < hi {
            let mid = (lo + hi) / 2;
            if (self.tops[mid + 1] as f64) <= low {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        let first = lo;
        hi = self.rows.len();
        while lo < hi {
            let mid = (lo + hi) / 2;
            if (self.tops[mid] as f64) < high {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        first..first.max(lo)
    }

    pub fn index_containing(&mut self, y: Px) -> Option<usize> {
        let range = self.indices_overlapping(y as f64, (y as f64) + 0.5);
        for i in range {
            if self.rows[i].height_px() > 0 && self.tops[i] <= y && y < self.tops[i + 1] {
                return Some(i);
            }
        }
        None
    }

    pub fn snapshot(&mut self) -> SimGeometrySnapshot {
        self.ensure_layout();
        SimGeometrySnapshot { tops: self.tops.clone(), positions: self.positions.clone(), rows: self.rows.clone() }
    }

    pub fn last_pin_target_index(&self) -> Option<usize> {
        self.rows.iter().rposition(|r| !r.flags.contains(RowFlags::SPONSORED))
    }

    pub fn replace_all(&mut self, new_rows: Vec<RowSpec>) {
        self.rows = new_rows;
        self.dirty = true;
    }

    pub fn insert(&mut self, new_rows: &[RowSpec], at: usize) {
        let idx = at.min(self.rows.len());
        self.rows.splice(idx..idx, new_rows.iter().copied());
        self.dirty = true;
    }

    pub fn remove_at(&mut self, index: usize) -> RowSpec {
        let r = self.rows.remove(index);
        self.dirty = true;
        r
    }

    pub fn set(&mut self, row: RowSpec, at: usize) {
        self.rows[at] = row;
        self.dirty = true;
    }
}
