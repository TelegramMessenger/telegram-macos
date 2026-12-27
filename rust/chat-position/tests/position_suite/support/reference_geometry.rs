use std::collections::{HashMap, HashSet};
use std::ops::Range;

use telegram_chat_position::*;

#[derive(Clone, Default)]
pub struct ReferenceGeometry {
    pub rows: Vec<RowSpec>,
    tops: Vec<Px>,
    positions: HashMap<RowKey, usize>,
    dirty: bool,
}

impl ReferenceGeometry {
    pub fn new() -> Self {
        Self { rows: Vec::new(), tops: vec![0], positions: HashMap::new(), dirty: false }
    }

    fn rebuild_if_needed(&mut self) {
        if !self.dirty {
            return;
        }
        self.tops.clear();
        self.tops.reserve(self.rows.len() + 1);
        self.positions.clear();
        self.positions.reserve(self.rows.len());
        let mut y: Px = 0;
        for (i, r) in self.rows.iter().enumerate() {
            self.tops.push(y);
            self.positions.insert(r.key, i);
            y += r.height_px();
        }
        self.tops.push(y);
        self.dirty = false;
    }

    pub fn count(&self) -> usize {
        self.rows.len()
    }

    pub fn total_px(&mut self) -> Px {
        self.rebuild_if_needed();
        self.tops[self.rows.len()]
    }

    pub fn contains(&mut self, key: RowKey) -> bool {
        self.index(key).is_some()
    }

    pub fn index(&mut self, key: RowKey) -> Option<usize> {
        self.rebuild_if_needed();
        self.positions.get(&key).copied()
    }

    pub fn first(&mut self) -> Option<RowHit> {
        self.row_at_index(0)
    }

    pub fn last(&mut self) -> Option<RowHit> {
        if self.rows.is_empty() {
            None
        } else {
            self.row_at_index(self.rows.len() - 1)
        }
    }

    pub fn row_of(&mut self, key: RowKey) -> Option<RowHit> {
        let i = self.index(key)?;
        self.row_at_index(i)
    }

    pub fn all_rows(&mut self) -> Vec<RowHit> {
        self.rebuild_if_needed();
        (0..self.rows.len()).filter_map(|i| self.row_at_index(i)).collect()
    }

    pub fn lower_bound(&mut self, order: HistoryOrder) -> Option<RowHit> {
        let i = self.rows.iter().position(|r| r.order >= order)?;
        self.row_at_index(i)
    }

    pub fn row_at_index(&mut self, i: usize) -> Option<RowHit> {
        if i >= self.rows.len() {
            return None;
        }
        self.rebuild_if_needed();
        let row = self.rows[i];
        Some(RowHit::new(row.key, i, self.tops[i], row.height_px(), row.flags, row.order))
    }

    pub fn row_at(&mut self, y: Px) -> Option<RowHit> {
        if y < 0 || self.rows.is_empty() {
            return None;
        }
        self.rebuild_if_needed();
        let mut last: isize = -1;
        let mut lo: isize = 0;
        let mut hi: isize = self.rows.len() as isize - 1;
        while lo <= hi {
            let mid = (lo + hi) / 2;
            if self.tops[mid as usize] <= y {
                last = mid;
                lo = mid + 1;
            } else {
                hi = mid - 1;
            }
        }
        if last < 0 {
            return None;
        }
        let u = last as usize;
        if y < self.tops[u] + self.rows[u].height_px() {
            self.row_at_index(u)
        } else {
            None
        }
    }

    pub fn first_reading_anchor(&mut self, at_or_below: Px, scan_limit: usize) -> Option<RowHit> {
        if scan_limit == 0 {
            return None;
        }
        let start = if at_or_below < 0 { 0 } else { self.row_at(at_or_below)?.index() };
        let end = (start + scan_limit).min(self.rows.len());
        for i in start..end {
            if self.rows[i].height_px() > 0 && self.rows[i].flags.is_disjoint(RowFlags::READING_EXCLUDED) {
                return self.row_at_index(i);
            }
        }
        None
    }

    pub fn last_pin_target(&mut self, scan_limit: usize) -> Option<RowHit> {
        if scan_limit == 0 {
            return None;
        }
        for i in (0..self.rows.len()).rev().take(scan_limit) {
            if !self.rows[i].flags.contains(RowFlags::SPONSORED) {
                return self.row_at_index(i);
            }
        }
        None
    }

    pub fn insert(&mut self, input: &[RowSpec], at: usize) -> usize {
        let mut seen: HashSet<RowKey> = self.rows.iter().map(|r| r.key).collect();
        let accepted: Vec<RowSpec> = input.iter().copied().filter(|r| seen.insert(r.key)).collect();
        let idx = at.min(self.rows.len());
        let count = accepted.len();
        self.rows.splice(idx..idx, accepted);
        self.dirty = true;
        count
    }

    pub fn remove_range(&mut self, indices: Range<usize>) {
        let lower = indices.start.min(self.rows.len());
        let upper = indices.end.max(lower).min(self.rows.len());
        self.rows.drain(lower..upper);
        self.dirty = true;
    }

    pub fn remove(&mut self, key: RowKey) -> Option<RowHit> {
        let row = self.row_of(key)?;
        self.remove_range(row.index()..(row.index() + 1));
        Some(row)
    }

    pub fn set_height(&mut self, key: RowKey, height_px: Px) {
        if let Some(i) = self.index(key) {
            self.rows[i].set_height_px(height_px);
            self.dirty = true;
        }
    }

    pub fn set_flags(&mut self, key: RowKey, new_flags: RowFlags) {
        if let Some(i) = self.index(key) {
            self.rows[i].flags = new_flags;
        }
    }

    pub fn set_order(&mut self, key: RowKey, order: HistoryOrder) {
        if let Some(i) = self.index(key) {
            self.rows[i].order = order;
        }
    }

    pub fn rename(&mut self, key: RowKey, to: RowKey) -> bool {
        if key == to {
            return self.contains(key);
        }
        let Some(i) = self.index(key) else { return false };
        if self.contains(to) {
            return false;
        }
        self.rows[i].key = to;
        self.dirty = true;
        true
    }

    pub fn move_row(&mut self, key: RowKey, to_index: usize) {
        let Some(i) = self.index(key) else { return };
        let row = self.rows.remove(i);
        let clamped = to_index.min(self.rows.len());
        self.rows.insert(clamped, row);
        self.dirty = true;
    }

    pub fn replace_all(&mut self, input: &[RowSpec]) {
        self.rows.clear();
        self.insert(input, 0);
    }

    pub fn rescale(&mut self, from: PixelScale, to: PixelScale) {
        for r in &mut self.rows {
            let scaled = ((r.height_px() as f64) * (to.factor() as f64) / (from.factor() as f64)).round() as Px;
            r.set_height_px(scaled);
        }
        self.dirty = true;
    }
}
