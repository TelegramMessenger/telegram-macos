use std::hash::{Hash, Hasher};
use std::ops::Range;
use std::sync::Arc;

use crate::height_tree::{HeightTree, NodeLoc, RowHitStamp};
use crate::rows::{HistoryOrder, RowFlags, RowKey, RowSpec};
use crate::units::{PixelScale, Px};

#[derive(Clone, Copy, Debug)]
pub struct RowHit {
    key: RowKey,
    index: usize,
    top_px: Px,
    height_px: Px,
    flags: RowFlags,
    order: HistoryOrder,
    stamp: RowHitStamp,
}

impl RowHit {
    #[inline]
    pub const fn new(
        key: RowKey,
        index: usize,
        top_px: Px,
        height_px: Px,
        flags: RowFlags,
        order: HistoryOrder,
    ) -> Self {
        Self { key, index, top_px, height_px, flags, order, stamp: RowHitStamp::NONE }
    }

    #[inline]
    pub(crate) const fn with_stamp(
        key: RowKey,
        index: usize,
        top_px: Px,
        height_px: Px,
        flags: RowFlags,
        order: HistoryOrder,
        stamp: RowHitStamp,
    ) -> Self {
        Self { key, index, top_px, height_px, flags, order, stamp }
    }

    #[inline]
    pub const fn key(&self) -> RowKey {
        self.key
    }

    #[inline]
    pub fn set_key(&mut self, key: RowKey) {
        self.key = key;
        self.stamp = RowHitStamp::NONE;
    }

    #[inline]
    pub const fn index(&self) -> usize {
        self.index
    }

    #[inline]
    pub fn set_index(&mut self, index: usize) {
        self.index = index;
        self.stamp = RowHitStamp::NONE;
    }

    #[inline]
    pub const fn top_px(&self) -> Px {
        self.top_px
    }

    #[inline]
    pub fn set_top_px(&mut self, top_px: Px) {
        self.top_px = top_px;
        self.stamp = RowHitStamp::NONE;
    }

    #[inline]
    pub const fn height_px(&self) -> Px {
        self.height_px
    }

    #[inline]
    pub fn set_height_px(&mut self, height_px: Px) {
        self.height_px = height_px;
        self.stamp = RowHitStamp::NONE;
    }

    #[inline]
    pub const fn flags(&self) -> RowFlags {
        self.flags
    }

    #[inline]
    pub fn set_flags(&mut self, flags: RowFlags) {
        self.flags = flags;
        self.stamp = RowHitStamp::NONE;
    }

    #[inline]
    pub const fn order(&self) -> HistoryOrder {
        self.order
    }

    #[inline]
    pub fn set_order(&mut self, order: HistoryOrder) {
        self.order = order;
        self.stamp = RowHitStamp::NONE;
    }

    #[inline]
    pub const fn bottom_px(&self) -> Px {
        self.top_px.saturating_add(self.height_px)
    }
}

impl PartialEq for RowHit {
    #[inline]
    fn eq(&self, other: &Self) -> bool {
        self.key == other.key
            && self.index == other.index
            && self.top_px == other.top_px
            && self.height_px == other.height_px
            && self.flags == other.flags
            && self.order == other.order
    }
}

impl Eq for RowHit {}

impl Hash for RowHit {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.key.hash(state);
        self.index.hash(state);
        self.top_px.hash(state);
        self.height_px.hash(state);
        self.flags.hash(state);
        self.order.hash(state);
    }
}

#[derive(Clone, Debug)]
pub struct RowGeometry {
    storage: Arc<HeightTree>,
}

impl Default for RowGeometry {
    fn default() -> Self {
        Self::with_capacity(512)
    }
}

impl RowGeometry {
    pub fn new() -> Self {
        Self::with_capacity(512)
    }

    pub fn with_capacity(capacity: usize) -> Self {
        Self { storage: Arc::new(HeightTree::with_capacity(capacity)) }
    }

    #[inline]
    pub fn count(&self) -> usize {
        self.storage.count()
    }

    #[inline]
    pub fn total_px(&self) -> Px {
        self.storage.total()
    }

    #[inline]
    pub fn is_empty(&self) -> bool {
        self.storage.is_empty()
    }

    #[inline]
    pub fn contains(&self, key: RowKey) -> bool {
        self.storage.contains(key)
    }

    #[inline]
    pub fn hit(&self, key: RowKey) -> Option<RowHit> {
        let loc = self.storage.locate(key)?;
        Some(self.make_hit_at(loc))
    }

    #[inline]
    pub fn top_px(&self, key: RowKey) -> Option<Px> {
        let loc = self.storage.locate(key)?;
        Some(self.storage.top_of(loc))
    }

    pub(crate) fn height_and_order(&self, key: RowKey) -> Option<(Px, HistoryOrder)> {
        let loc = self.storage.locate(key)?;
        Some((self.storage.height_at(loc), self.storage.order_at(loc)))
    }

    #[inline]
    pub fn height_px(&self, key: RowKey) -> Option<Px> {
        let loc = self.storage.locate(key)?;
        Some(self.storage.height_at(loc))
    }

    #[inline]
    pub fn order(&self, key: RowKey) -> Option<HistoryOrder> {
        let loc = self.storage.locate(key)?;
        Some(self.storage.order_at(loc))
    }

    #[inline]
    pub fn index(&self, key: RowKey) -> Option<usize> {
        let loc = self.storage.locate(key)?;
        Some(self.storage.index_of(loc))
    }

    #[inline]
    pub fn row_at(&self, y: Px) -> Option<RowHit> {
        let (loc, top, index) = self.storage.loc_at_y(y)?;
        Some(self.make_hit(loc, top, index))
    }

    #[inline]
    pub(crate) fn key_at_index(&self, index: usize) -> Option<RowKey> {
        self.storage.key_at_index(index)
    }

    #[inline]
    pub fn key_at(&self, y: Px) -> Option<RowKey> {
        self.storage.key_at_y(y)
    }

    #[inline]
    pub fn first(&self) -> Option<RowHit> {
        let loc = self.storage.first_loc()?;
        Some(self.make_hit(loc, 0, 0))
    }

    #[inline]
    pub fn last(&self) -> Option<RowHit> {
        let loc = self.storage.last_loc()?;
        let h = self.storage.height_at(loc);
        Some(self.make_hit(loc, self.total_px().saturating_sub(h), self.count() - 1))
    }

    #[inline]
    pub fn next(&self, after: &RowHit) -> Option<RowHit> {
        self.neighbor(after, true)
    }

    #[inline]
    pub fn previous(&self, before: &RowHit) -> Option<RowHit> {
        self.neighbor(before, false)
    }

    #[inline]
    pub fn walk_keys(&self, first: &RowHit, visit: impl FnMut(RowKey, Option<RowKey>) -> bool) {
        self.storage.walk_keys(first.key, visit);
    }

    #[inline]
    fn neighbor(&self, hit: &RowHit, forward: bool) -> Option<RowHit> {
        let loc = self.storage.locate(hit.key)?;
        let adjacent = if forward { self.storage.successor(loc)? } else { self.storage.predecessor(loc)? };
        if hit.stamp != self.storage.stamp() {
            return Some(self.make_hit_at(adjacent));
        }
        let top = if forward {
            hit.top_px.saturating_add(self.storage.height_at(loc))
        } else {
            hit.top_px.saturating_sub(self.storage.height_at(adjacent))
        };
        let index = if forward { hit.index + 1 } else { hit.index - 1 };
        Some(self.make_hit(adjacent, top, index))
    }

    #[inline]
    pub fn first_reading_anchor(&self, at_or_below: Px, scan_limit: usize) -> Option<RowHit> {
        let (loc, top, index) = self.storage.first_reading_anchor(at_or_below, scan_limit)?;
        Some(self.make_hit(loc, top, index))
    }

    #[inline]
    pub fn last_pin_target(&self, scan_limit: usize) -> Option<RowHit> {
        let (loc, top, index) = self.storage.last_pin_target(scan_limit)?;
        Some(self.make_hit(loc, top, index))
    }

    #[inline]
    pub fn lower_bound(&self, order: HistoryOrder) -> Option<RowHit> {
        let (loc, top, index) = self.storage.lower_bound(order)?;
        Some(self.make_hit(loc, top, index))
    }

    pub fn insert(&mut self, rows: &[RowSpec], at: isize) -> usize {
        self.insert_with(rows, at, |_| {})
    }

    pub fn insert_with(&mut self, rows: &[RowSpec], at: isize, on_insert: impl FnMut(RowSpec)) -> usize {
        if rows.is_empty() {
            return 0;
        }
        let tree = self.make_unique();
        let clamped = if at <= 0 { 0 } else { (at as usize).min(tree.count()) };
        tree.insert(rows, clamped, on_insert)
    }

    pub fn remove(&mut self, key: RowKey) -> Option<RowHit> {
        let removed = self.hit(key)?;
        self.remove_single(key);
        Some(removed)
    }

    pub fn remove_single(&mut self, key: RowKey) {
        let tree = self.make_unique();
        tree.remove_single(key);
    }

    pub fn remove_range(&mut self, indices: Range<isize>) {
        if indices.is_empty() || self.is_empty() {
            return;
        }
        let tree = self.make_unique();
        let from = if indices.start <= 0 { 0 } else { (indices.start as usize).min(tree.count()) };
        let to = if indices.end <= 0 { 0 } else { (indices.end as usize).min(tree.count()) };
        tree.remove_range(from, to);
    }

    pub fn replace_height(&mut self, key: RowKey, height_px: Px) -> Option<(Px, Px)> {
        self.update(key, height_px, None)
    }

    pub(crate) fn update_order_if_same_height(&mut self, key: RowKey, height_px: Px, order: HistoryOrder) -> bool {
        let Some(loc) = self.storage.locate(key) else { return false };
        if self.storage.height_at(loc) != height_px {
            return false;
        }
        self.make_unique().update_at(loc, height_px, height_px, Some(order));
        true
    }

    pub(crate) fn update(&mut self, key: RowKey, height_px: Px, order: Option<HistoryOrder>) -> Option<(Px, Px)> {
        let loc = self.storage.locate(key)?;
        let old = self.storage.height_at(loc);
        let new = RowSpec::storable_height(height_px);
        if new != old || order.is_some() {
            self.make_unique().update_at(loc, old, new, order);
        }
        Some((old, new))
    }

    pub fn set_flags(&mut self, key: RowKey, flags: RowFlags) {
        let Some(loc) = self.storage.locate(key) else { return };
        if self.storage.flags_at(loc) == flags {
            return;
        }
        let tree = self.make_unique();
        tree.set_flags_at(loc, flags);
    }

    pub fn rename(&mut self, key: RowKey, to: RowKey) -> bool {
        if key == to {
            return self.contains(key);
        }
        if !self.contains(key) || self.contains(to) {
            return false;
        }
        let tree = self.make_unique();
        tree.rename(key, to)
    }

    pub fn replace_all(&mut self, rows: &[RowSpec]) {
        let tree = self.make_unique();
        tree.replace_all(rows);
    }

    pub fn rescale(&mut self, from: PixelScale, to: PixelScale) {
        if from == to || self.is_empty() {
            return;
        }
        let tree = self.make_unique();
        tree.rescale_heights(|h| {
            let scaled = from.rescale(h as Px, to);
            RowSpec::storable_height(scaled) as i32
        });
    }

    #[inline]
    fn make_hit_at(&self, loc: NodeLoc) -> RowHit {
        let (top, index) = self.storage.position_of(loc);
        self.make_hit(loc, top, index)
    }

    #[inline]
    fn make_hit(&self, loc: NodeLoc, top_px: Px, index: usize) -> RowHit {
        RowHit::with_stamp(
            self.storage.key_at(loc),
            index,
            top_px,
            self.storage.height_at(loc),
            self.storage.flags_at(loc),
            self.storage.order_at(loc),
            self.storage.stamp(),
        )
    }

    #[inline]
    fn make_unique(&mut self) -> &mut HeightTree {
        let tree = Arc::make_mut(&mut self.storage);
        tree.bump_edits();
        tree
    }
}
