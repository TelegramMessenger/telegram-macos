use std::sync::atomic::{AtomicU64, Ordering};

use crate::key_map::KeyMap;
use crate::rows::{HistoryOrder, RowFlags, RowKey, RowSpec};
use crate::units::Px;

const LEAF_CAP: usize = 32;
const LEAF_MIN: usize = 16;
const INT_CAP: usize = 32;
const INT_MIN: usize = 16;
const NONE: u32 = u32::MAX;

static NEXT_LINEAGE: AtomicU64 = AtomicU64::new(1);

#[inline]
fn next_lineage() -> u64 {
    NEXT_LINEAGE.fetch_add(1, Ordering::Relaxed)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct RowHitStamp {
    pub(crate) lineage: u64,
    pub(crate) edits: u64,
}

impl RowHitStamp {
    pub(crate) const NONE: RowHitStamp = RowHitStamp { lineage: 0, edits: 0 };
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Leaf {
    pub(crate) keys: [i64; LEAF_CAP],
    heights: [i32; LEAF_CAP],
    order_major: [i64; LEAF_CAP],
    order_minor: [i32; LEAF_CAP],
    flags: [u8; LEAF_CAP],
    sum: i64,
    parent: u32,
    prev: u32,
    next: u32,
    len: u8,
}

impl Leaf {
    const fn empty() -> Self {
        Self {
            keys: [0; LEAF_CAP],
            heights: [0; LEAF_CAP],
            order_major: [0; LEAF_CAP],
            order_minor: [0; LEAF_CAP],
            flags: [0; LEAF_CAP],
            sum: 0,
            parent: NONE,
            prev: NONE,
            next: NONE,
            len: 0,
        }
    }

    #[inline(always)]
    fn slot_at_offset(&self, mut rem: i64) -> Option<(usize, i64)> {
        let len = self.len as usize;
        if rem + rem >= self.sum {
            let mut tail = self.sum;
            let mut i = len;
            while i >= 4 {
                let s = (self.heights[i - 1] as i64)
                    + (self.heights[i - 2] as i64)
                    + (self.heights[i - 3] as i64)
                    + (self.heights[i - 4] as i64);
                let next_tail = tail - s;
                if next_tail <= rem {
                    break;
                }
                tail = next_tail;
                i -= 4;
            }
            while i > 0 {
                i -= 1;
                tail -= self.heights[i] as i64;
                if tail <= rem {
                    return Some((i, tail));
                }
            }
            return None;
        }
        let mut i = 0usize;
        let mut base = 0i64;
        while i + 4 <= len {
            let s = (self.heights[i] as i64)
                + (self.heights[i + 1] as i64)
                + (self.heights[i + 2] as i64)
                + (self.heights[i + 3] as i64);
            if rem < s {
                break;
            }
            rem -= s;
            base += s;
            i += 4;
        }
        while i < len {
            let rh = self.heights[i] as i64;
            if rem < rh {
                return Some((i, base));
            }
            rem -= rh;
            base += rh;
            i += 1;
        }
        None
    }

    #[inline(always)]
    fn prefix_sum(&self, slot: usize) -> i64 {
        let mut s = 0i64;
        for &h in &self.heights[..slot] {
            s = s.saturating_add(h as i64);
        }
        s
    }

    #[inline]
    fn recompute_sum(&mut self) {
        let len = self.len as usize;
        let mut s = 0i64;
        for &h in &self.heights[..len] {
            s = s.saturating_add(h as i64);
        }
        self.sum = s;
    }

    #[inline]
    fn max_order(&self) -> HistoryOrder {
        let len = self.len as usize;
        if len == 0 {
            return HistoryOrder::new(i64::MIN, i32::MIN);
        }
        let mut best = HistoryOrder::new(self.order_major[0], self.order_minor[0]);
        for i in 1..len {
            let o = HistoryOrder::new(self.order_major[i], self.order_minor[i]);
            if o > best {
                best = o;
            }
        }
        best
    }
}

#[derive(Clone, Copy, Debug)]
struct Internal {
    children: [u32; INT_CAP],
    sums: [i64; INT_CAP],
    sizes: [u32; INT_CAP],
    max_major: [i64; INT_CAP],
    max_minor: [i32; INT_CAP],
    parent: u32,
    len: u8,
    height: u8,
}

impl Internal {
    const fn empty(height: u8) -> Self {
        Self {
            children: [NONE; INT_CAP],
            sums: [0; INT_CAP],
            sizes: [0; INT_CAP],
            max_major: [i64::MIN; INT_CAP],
            max_minor: [i32::MIN; INT_CAP],
            parent: NONE,
            len: 0,
            height,
        }
    }

    #[inline(always)]
    fn find_child(&self, child: u32) -> Option<usize> {
        let len = self.len as usize;
        for i in 0..len {
            if self.children[i] == child {
                return Some(i);
            }
        }
        None
    }

    #[inline]
    fn summary(&self) -> (i64, u32, HistoryOrder) {
        let len = self.len as usize;
        let mut sum = 0i64;
        let mut size = 0u32;
        let mut best = if len > 0 {
            HistoryOrder::new(self.max_major[0], self.max_minor[0])
        } else {
            HistoryOrder::new(i64::MIN, i32::MIN)
        };
        for i in 0..len {
            sum = sum.saturating_add(self.sums[i]);
            size = size.saturating_add(self.sizes[i]);
            let o = HistoryOrder::new(self.max_major[i], self.max_minor[i]);
            if o > best {
                best = o;
            }
        }
        (sum, size, best)
    }
}

#[derive(Clone, Copy, Debug)]
struct Subtree {
    root: u32,
    height: u8,
    first_leaf: u32,
    last_leaf: u32,
    count: usize,
    sum: i64,
}

impl Subtree {
    const EMPTY: Subtree = Subtree { root: NONE, height: 0, first_leaf: NONE, last_leaf: NONE, count: 0, sum: 0 };

    #[inline(always)]
    fn is_empty(self) -> bool {
        self.root == NONE
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct NodeLoc {
    pub(crate) leaf: u32,
    pub(crate) slot: u8,
}

#[derive(Debug)]
pub(crate) struct HeightTree {
    leaves: Vec<Leaf>,
    internals: Vec<Internal>,
    free_leaves: Vec<u32>,
    free_internals: Vec<u32>,
    key_map: KeyMap,
    root: u32,
    root_height: u8,
    first_leaf: u32,
    last_leaf: u32,
    total_count: usize,
    total_sum: i64,
    edits: u64,
    lineage: u64,
}

impl Clone for HeightTree {
    fn clone(&self) -> Self {
        Self {
            leaves: self.leaves.clone(),
            internals: self.internals.clone(),
            free_leaves: self.free_leaves.clone(),
            free_internals: self.free_internals.clone(),
            key_map: self.key_map.clone(),
            root: self.root,
            root_height: self.root_height,
            first_leaf: self.first_leaf,
            last_leaf: self.last_leaf,
            total_count: self.total_count,
            total_sum: self.total_sum,
            edits: self.edits,
            lineage: next_lineage(),
        }
    }
}

impl HeightTree {
    pub(crate) fn with_capacity(capacity: usize) -> Self {
        let leaf_cap = capacity.div_ceil(LEAF_CAP);
        let int_cap = if leaf_cap > 1 { leaf_cap.div_ceil(INT_CAP) + 2 } else { 0 };
        Self {
            leaves: Vec::with_capacity(leaf_cap),
            internals: Vec::with_capacity(int_cap),
            free_leaves: Vec::new(),
            free_internals: Vec::new(),
            key_map: KeyMap::with_capacity(capacity),
            root: NONE,
            root_height: 0,
            first_leaf: NONE,
            last_leaf: NONE,
            total_count: 0,
            total_sum: 0,
            edits: 0,
            lineage: next_lineage(),
        }
    }

    #[inline(always)]
    pub(crate) fn stamp(&self) -> RowHitStamp {
        RowHitStamp { lineage: self.lineage, edits: self.edits }
    }

    #[inline(always)]
    pub(crate) fn bump_edits(&mut self) {
        self.edits = self.edits.wrapping_add(1);
    }

    #[inline(always)]
    pub(crate) fn count(&self) -> usize {
        self.total_count
    }

    #[inline(always)]
    pub(crate) fn total(&self) -> i64 {
        self.total_sum
    }

    #[inline(always)]
    pub(crate) fn is_empty(&self) -> bool {
        self.root == NONE
    }

    #[inline(always)]
    fn as_subtree(&self) -> Subtree {
        Subtree {
            root: self.root,
            height: self.root_height,
            first_leaf: self.first_leaf,
            last_leaf: self.last_leaf,
            count: self.total_count,
            sum: self.total_sum,
        }
    }

    #[inline(always)]
    fn set_subtree(&mut self, t: Subtree) {
        self.root = t.root;
        self.root_height = t.height;
        self.first_leaf = t.first_leaf;
        self.last_leaf = t.last_leaf;
        self.total_count = t.count;
        self.total_sum = t.sum;
        if t.root != NONE {
            if t.height == 0 {
                self.leaves[t.root as usize].parent = NONE;
            } else {
                self.internals[t.root as usize].parent = NONE;
            }
        }
    }

    #[inline]
    fn alloc_leaf(&mut self) -> u32 {
        if let Some(id) = self.free_leaves.pop() {
            self.leaves[id as usize] = Leaf::empty();
            return id;
        }
        let id = self.leaves.len() as u32;
        self.leaves.push(Leaf::empty());
        id
    }

    #[inline]
    fn free_leaf(&mut self, id: u32) {
        self.free_leaves.push(id);
    }

    #[inline]
    fn alloc_internal(&mut self, height: u8) -> u32 {
        if let Some(id) = self.free_internals.pop() {
            self.internals[id as usize] = Internal::empty(height);
            return id;
        }
        let id = self.internals.len() as u32;
        self.internals.push(Internal::empty(height));
        id
    }

    #[inline]
    fn free_internal(&mut self, id: u32) {
        self.free_internals.push(id);
    }

    #[inline(always)]
    fn set_child_parent(&mut self, child: u32, child_height: u8, parent: u32) {
        if child_height == 0 {
            self.leaves[child as usize].parent = parent;
        } else {
            self.internals[child as usize].parent = parent;
        }
    }

    #[inline(always)]
    fn node_summary(&self, node: u32, height: u8) -> (i64, u32, HistoryOrder) {
        if height == 0 {
            let leaf = &self.leaves[node as usize];
            (leaf.sum, leaf.len as u32, leaf.max_order())
        } else {
            self.internals[node as usize].summary()
        }
    }

    #[inline(always)]
    pub(crate) fn contains(&self, key: RowKey) -> bool {
        self.key_map.contains(key.0, &self.leaves)
    }

    #[inline(always)]
    pub(crate) fn locate(&self, key: RowKey) -> Option<NodeLoc> {
        let (leaf, slot) = self.key_map.get(key.0, &self.leaves)?;
        Some(NodeLoc { leaf, slot })
    }

    #[inline(always)]
    pub(crate) fn key_at(&self, loc: NodeLoc) -> RowKey {
        RowKey(self.leaves[loc.leaf as usize].keys[loc.slot as usize])
    }

    #[inline(always)]
    pub(crate) fn height_at(&self, loc: NodeLoc) -> Px {
        self.leaves[loc.leaf as usize].heights[loc.slot as usize] as Px
    }

    #[inline(always)]
    pub(crate) fn flags_at(&self, loc: NodeLoc) -> RowFlags {
        RowFlags(self.leaves[loc.leaf as usize].flags[loc.slot as usize])
    }

    #[inline(always)]
    pub(crate) fn order_at(&self, loc: NodeLoc) -> HistoryOrder {
        let l = &self.leaves[loc.leaf as usize];
        HistoryOrder::new(l.order_major[loc.slot as usize], l.order_minor[loc.slot as usize])
    }

    #[inline(always)]
    pub(crate) fn position_of(&self, loc: NodeLoc) -> (i64, usize) {
        let leaf = &self.leaves[loc.leaf as usize];
        let mut top = leaf.prefix_sum(loc.slot as usize);
        let mut idx = loc.slot as usize;
        let mut child = loc.leaf;
        let mut parent = leaf.parent;
        while parent != NONE {
            let p = &self.internals[parent as usize];
            if let Some(pos) = p.find_child(child) {
                for i in 0..pos {
                    top = top.saturating_add(p.sums[i]);
                    idx += p.sizes[i] as usize;
                }
            }
            child = parent;
            parent = p.parent;
        }
        (top, idx)
    }

    #[inline(always)]
    pub(crate) fn top_of(&self, loc: NodeLoc) -> i64 {
        let leaf = &self.leaves[loc.leaf as usize];
        let mut top = leaf.prefix_sum(loc.slot as usize);
        let mut child = loc.leaf;
        let mut parent = leaf.parent;
        while parent != NONE {
            let p = &self.internals[parent as usize];
            if let Some(pos) = p.find_child(child) {
                for i in 0..pos {
                    top = top.saturating_add(p.sums[i]);
                }
            }
            child = parent;
            parent = p.parent;
        }
        top
    }

    #[inline(always)]
    pub(crate) fn index_of(&self, loc: NodeLoc) -> usize {
        let leaf = &self.leaves[loc.leaf as usize];
        let mut idx = loc.slot as usize;
        let mut child = loc.leaf;
        let mut parent = leaf.parent;
        while parent != NONE {
            let p = &self.internals[parent as usize];
            if let Some(pos) = p.find_child(child) {
                for i in 0..pos {
                    idx += p.sizes[i] as usize;
                }
            }
            child = parent;
            parent = p.parent;
        }
        idx
    }

    #[inline(always)]
    pub(crate) fn first_loc(&self) -> Option<NodeLoc> {
        if self.first_leaf == NONE {
            return None;
        }
        Some(NodeLoc { leaf: self.first_leaf, slot: 0 })
    }

    #[inline(always)]
    pub(crate) fn last_loc(&self) -> Option<NodeLoc> {
        if self.last_leaf == NONE {
            return None;
        }
        let len = self.leaves[self.last_leaf as usize].len;
        if len == 0 {
            return None;
        }
        Some(NodeLoc { leaf: self.last_leaf, slot: len - 1 })
    }

    #[inline(always)]
    pub(crate) fn successor(&self, loc: NodeLoc) -> Option<NodeLoc> {
        let leaf = &self.leaves[loc.leaf as usize];
        let next_slot = loc.slot as usize + 1;
        if next_slot < leaf.len as usize {
            return Some(NodeLoc { leaf: loc.leaf, slot: next_slot as u8 });
        }
        if leaf.next != NONE {
            return Some(NodeLoc { leaf: leaf.next, slot: 0 });
        }
        None
    }

    #[inline(always)]
    pub(crate) fn predecessor(&self, loc: NodeLoc) -> Option<NodeLoc> {
        if loc.slot > 0 {
            return Some(NodeLoc { leaf: loc.leaf, slot: loc.slot - 1 });
        }
        let prev = self.leaves[loc.leaf as usize].prev;
        if prev != NONE {
            let len = self.leaves[prev as usize].len;
            if len > 0 {
                return Some(NodeLoc { leaf: prev, slot: len - 1 });
            }
        }
        None
    }

    pub(crate) fn key_at_y(&self, y: i64) -> Option<RowKey> {
        if y < 0 || y >= self.total_sum || self.root == NONE {
            return None;
        }
        if self.total_sum == i64::MAX {
            return self.loc_at_y_saturating(y).map(|(loc, _, _)| self.key_at(loc));
        }
        let last = &self.leaves[self.last_leaf as usize];
        let tail_start = self.total_sum - last.sum;
        if y >= tail_start {
            let (slot, _) = last.slot_at_offset(y - tail_start)?;
            return Some(RowKey(last.keys[slot]));
        }
        let first = &self.leaves[self.first_leaf as usize];
        if y < first.sum {
            let (slot, _) = first.slot_at_offset(y)?;
            return Some(RowKey(first.keys[slot]));
        }
        let mut node = self.root;
        let mut h = self.root_height;
        let mut rem = y;
        while h > 0 {
            let p = &self.internals[node as usize];
            let len = p.len as usize;
            let mut i = 0usize;
            while i + 4 <= len {
                let s = (p.sums[i] + p.sums[i + 1]) + (p.sums[i + 2] + p.sums[i + 3]);
                if rem < s {
                    break;
                }
                rem -= s;
                i += 4;
            }
            let mut found = false;
            while i < len {
                let s = p.sums[i];
                if rem < s {
                    node = p.children[i];
                    found = true;
                    break;
                }
                rem -= s;
                i += 1;
            }
            if !found {
                return None;
            }
            h -= 1;
        }
        let leaf = &self.leaves[node as usize];
        let (slot, _) = leaf.slot_at_offset(rem)?;
        Some(RowKey(leaf.keys[slot]))
    }

    pub(crate) fn loc_at_y(&self, y: i64) -> Option<(NodeLoc, i64, usize)> {
        if y < 0 || y >= self.total_sum || self.root == NONE {
            return None;
        }
        if self.total_sum == i64::MAX {
            return self.loc_at_y_saturating(y);
        }
        let last = &self.leaves[self.last_leaf as usize];
        let tail_start = self.total_sum - last.sum;
        if y >= tail_start {
            let (slot, local_base) = last.slot_at_offset(y - tail_start)?;
            return Some((
                NodeLoc { leaf: self.last_leaf, slot: slot as u8 },
                tail_start + local_base,
                self.total_count - last.len as usize + slot,
            ));
        }
        let first = &self.leaves[self.first_leaf as usize];
        if y < first.sum {
            let (slot, local_base) = first.slot_at_offset(y)?;
            return Some((NodeLoc { leaf: self.first_leaf, slot: slot as u8 }, local_base, slot));
        }
        let mut node = self.root;
        let mut h = self.root_height;
        let mut rem = y;
        let mut index = 0usize;
        while h > 0 {
            let p = &self.internals[node as usize];
            let len = p.len as usize;
            let mut i = 0usize;
            while i + 4 <= len {
                let s = (p.sums[i] + p.sums[i + 1]) + (p.sums[i + 2] + p.sums[i + 3]);
                if rem < s {
                    break;
                }
                rem -= s;
                index +=
                    p.sizes[i] as usize + p.sizes[i + 1] as usize + p.sizes[i + 2] as usize + p.sizes[i + 3] as usize;
                i += 4;
            }
            let mut found = false;
            while i < len {
                let s = p.sums[i];
                if rem < s {
                    node = p.children[i];
                    found = true;
                    break;
                }
                rem -= s;
                index += p.sizes[i] as usize;
                i += 1;
            }
            if !found {
                return None;
            }
            h -= 1;
        }
        let leaf = &self.leaves[node as usize];
        let (slot, local_base) = leaf.slot_at_offset(rem)?;
        Some((NodeLoc { leaf: node, slot: slot as u8 }, (y - rem) + local_base, index + slot))
    }

    fn loc_at_y_saturating(&self, y: i64) -> Option<(NodeLoc, i64, usize)> {
        let mut node = self.root;
        let mut h = self.root_height;
        let mut base = 0i64;
        let mut index = 0usize;
        while h > 0 {
            let p = &self.internals[node as usize];
            let len = p.len as usize;
            let mut found = false;
            for i in 0..len {
                let s = p.sums[i];
                if y < base.saturating_add(s) {
                    node = p.children[i];
                    found = true;
                    break;
                }
                base = base.saturating_add(s);
                index += p.sizes[i] as usize;
            }
            if !found {
                return None;
            }
            h -= 1;
        }
        let leaf = &self.leaves[node as usize];
        let len = leaf.len as usize;
        for i in 0..len {
            let rh = leaf.heights[i] as i64;
            if y < base.saturating_add(rh) {
                return Some((NodeLoc { leaf: node, slot: i as u8 }, base, index + i));
            }
            base = base.saturating_add(rh);
        }
        None
    }

    pub(crate) fn lower_bound(&self, probe: HistoryOrder) -> Option<(NodeLoc, i64, usize)> {
        if self.root == NONE {
            return None;
        }
        let mut node = self.root;
        let mut h = self.root_height;
        let mut base = 0i64;
        let mut index = 0usize;
        while h > 0 {
            let p = &self.internals[node as usize];
            let len = p.len as usize;
            let mut found = false;
            for i in 0..len {
                let o = HistoryOrder::new(p.max_major[i], p.max_minor[i]);
                if o >= probe {
                    node = p.children[i];
                    found = true;
                    break;
                }
                base = base.saturating_add(p.sums[i]);
                index += p.sizes[i] as usize;
            }
            if !found {
                return None;
            }
            h -= 1;
        }
        let leaf = &self.leaves[node as usize];
        let len = leaf.len as usize;
        for i in 0..len {
            let o = HistoryOrder::new(leaf.order_major[i], leaf.order_minor[i]);
            if o >= probe {
                return Some((NodeLoc { leaf: node, slot: i as u8 }, base, index + i));
            }
            base = base.saturating_add(leaf.heights[i] as i64);
        }
        None
    }

    pub(crate) fn first_reading_anchor(&self, y: i64, scan_limit: usize) -> Option<(NodeLoc, i64, usize)> {
        if scan_limit == 0 || self.root == NONE {
            return None;
        }
        let (mut loc, mut top, mut index) = if y < 0 { (self.first_loc()?, 0i64, 0usize) } else { self.loc_at_y(y)? };
        for examined in 1..=scan_limit {
            let leaf = &self.leaves[loc.leaf as usize];
            let s = loc.slot as usize;
            let h = leaf.heights[s];
            if h > 0 && RowFlags(leaf.flags[s]).is_disjoint(RowFlags::READING_EXCLUDED) {
                return Some((loc, top, index));
            }
            if examined == scan_limit {
                break;
            }
            top = top.saturating_add(h as i64);
            index += 1;
            loc = self.successor(loc)?;
        }
        None
    }

    pub(crate) fn last_pin_target(&self, scan_limit: usize) -> Option<(NodeLoc, i64, usize)> {
        if scan_limit == 0 || self.last_leaf == NONE {
            return None;
        }
        let mut loc = self.last_loc()?;
        let mut top = self.total_sum;
        let mut index = self.total_count - 1;
        for examined in 1..=scan_limit {
            let leaf = &self.leaves[loc.leaf as usize];
            let s = loc.slot as usize;
            top = top.saturating_sub(leaf.heights[s] as i64);
            if !RowFlags(leaf.flags[s]).contains(RowFlags::SPONSORED) {
                return Some((loc, top, index));
            }
            if examined == scan_limit {
                break;
            }
            if index == 0 {
                break;
            }
            index -= 1;
            loc = self.predecessor(loc)?;
        }
        None
    }

    pub(crate) fn walk_keys(&self, first_key: RowKey, mut visit: impl FnMut(RowKey, Option<RowKey>) -> bool) {
        let Some(mut loc) = self.locate(first_key) else {
            let _ = visit(first_key, None);
            return;
        };
        let mut key = first_key;
        while let Some(next_loc) = self.successor(loc) {
            let next_key = self.key_at(next_loc);
            if !visit(key, Some(next_key)) {
                return;
            }
            key = next_key;
            loc = next_loc;
        }
        let _ = visit(key, None);
    }

    #[inline]
    pub(crate) fn update_at(&mut self, loc: NodeLoc, old: Px, new: Px, order: Option<HistoryOrder>) {
        let delta = new - old;
        let leaf = &mut self.leaves[loc.leaf as usize];
        leaf.heights[loc.slot as usize] = new as i32;
        leaf.sum = leaf.sum.saturating_add(delta);
        self.total_sum = self.total_sum.saturating_add(delta);
        let mut parent = leaf.parent;
        if let Some(order) = order {
            leaf.order_major[loc.slot as usize] = order.major;
            leaf.order_minor[loc.slot as usize] = order.minor;
            self.refresh_ancestors_from(loc.leaf, 0, parent);
            return;
        }
        let mut child = loc.leaf;
        while parent != NONE {
            let p = &mut self.internals[parent as usize];
            if let Some(pos) = p.find_child(child) {
                p.sums[pos] = p.sums[pos].saturating_add(delta);
            }
            child = parent;
            parent = p.parent;
        }
    }

    #[inline]
    pub(crate) fn set_flags_at(&mut self, loc: NodeLoc, flags: RowFlags) {
        self.leaves[loc.leaf as usize].flags[loc.slot as usize] = flags.0;
    }

    pub(crate) fn rename(&mut self, key: RowKey, new_key: RowKey) -> bool {
        if key == new_key {
            return self.contains(key);
        }
        let Some((leaf_idx, slot)) = self.key_map.get(key.0, &self.leaves) else { return false };
        if self.key_map.contains(new_key.0, &self.leaves) {
            return false;
        }
        self.key_map.remove(key.0, &self.leaves);
        self.leaves[leaf_idx as usize].keys[slot as usize] = new_key.0;
        self.key_map.insert_if_absent(new_key.0, leaf_idx, slot as usize, &self.leaves);
        true
    }

    pub(crate) fn rescale_heights(&mut self, mut transform: impl FnMut(i32) -> i32) {
        if self.first_leaf == NONE {
            return;
        }
        let mut total = 0i64;
        let mut leaf_id = self.first_leaf;
        while leaf_id != NONE {
            let leaf = &mut self.leaves[leaf_id as usize];
            let len = leaf.len as usize;
            let mut sum = 0i64;
            for i in 0..len {
                let h = transform(leaf.heights[i]);
                leaf.heights[i] = h;
                sum = sum.saturating_add(h as i64);
            }
            leaf.sum = sum;
            total = total.saturating_add(sum);
            leaf_id = leaf.next;
        }
        self.total_sum = total;
        if self.root_height > 0 {
            self.refresh_sums_recursive(self.root, self.root_height);
        }
    }

    fn refresh_sums_recursive(&mut self, node: u32, height: u8) -> i64 {
        if height == 0 {
            return self.leaves[node as usize].sum;
        }
        let len = self.internals[node as usize].len as usize;
        let mut total = 0i64;
        for i in 0..len {
            let child = self.internals[node as usize].children[i];
            let s = self.refresh_sums_recursive(child, height - 1);
            self.internals[node as usize].sums[i] = s;
            total = total.saturating_add(s);
        }
        total
    }

    pub(crate) fn remove_all(&mut self) {
        self.key_map.clear();
        self.leaves.clear();
        self.internals.clear();
        self.free_leaves.clear();
        self.free_internals.clear();
        self.root = NONE;
        self.root_height = 0;
        self.first_leaf = NONE;
        self.last_leaf = NONE;
        self.total_count = 0;
        self.total_sum = 0;
    }

    pub(crate) fn replace_all(&mut self, rows: &[RowSpec]) {
        self.remove_all();
        if rows.is_empty() {
            return;
        }
        self.key_map.reserve_total(rows.len(), &self.leaves);
        let est_leaves = rows.len().div_ceil(LEAF_CAP);
        if self.leaves.capacity() < est_leaves {
            self.leaves.reserve(est_leaves - self.leaves.len());
        }
        let (sub, _) = self.build_run(rows, |_| {});
        self.set_subtree(sub);
    }

    pub(crate) fn insert(&mut self, rows: &[RowSpec], index: usize, mut on_insert: impl FnMut(RowSpec)) -> usize {
        if rows.is_empty() {
            return 0;
        }
        if rows.len() == 1 {
            let spec = rows[0];
            if self.key_map.contains(spec.key.0, &self.leaves) {
                return 0;
            }
            if self.root != NONE && self.try_insert_single_fast(spec, index) {
                on_insert(spec);
                return 1;
            }
        }
        let (run, added) = self.build_run(rows, on_insert);
        if run.is_empty() {
            return 0;
        }
        let cur = self.as_subtree();
        if cur.is_empty() {
            self.set_subtree(run);
            return added;
        }
        let next = if index == 0 {
            self.join_trees(run, cur)
        } else if index >= cur.count {
            self.join_trees(cur, run)
        } else {
            let (a, b) = self.split_tree(cur, index);
            let ab = self.join_trees(a, run);
            self.join_trees(ab, b)
        };
        self.set_subtree(next);
        added
    }

    fn try_insert_single_fast(&mut self, spec: RowSpec, index: usize) -> bool {
        let clamped = index.min(self.total_count);
        let (leaf_id, slot) = if clamped == 0 {
            (self.first_leaf, 0usize)
        } else if clamped == self.total_count {
            let l = self.last_leaf;
            (l, self.leaves[l as usize].len as usize)
        } else {
            match self.leaf_slot_at_index(clamped) {
                Some(pair) => pair,
                None => return false,
            }
        };
        let len = self.leaves[leaf_id as usize].len as usize;
        if len >= LEAF_CAP {
            return false;
        }
        let h = spec.height_px() as i32;
        for i in (slot..len).rev() {
            let k = self.leaves[leaf_id as usize].keys[i];
            {
                let leaf = &mut self.leaves[leaf_id as usize];
                leaf.keys[i + 1] = k;
                leaf.heights[i + 1] = leaf.heights[i];
                leaf.order_major[i + 1] = leaf.order_major[i];
                leaf.order_minor[i + 1] = leaf.order_minor[i];
                leaf.flags[i + 1] = leaf.flags[i];
            }
            self.key_map.set_existing(k, leaf_id, i + 1, &self.leaves);
        }
        let parent = {
            let leaf = &mut self.leaves[leaf_id as usize];
            leaf.keys[slot] = spec.key.0;
            leaf.heights[slot] = h;
            leaf.order_major[slot] = spec.order.major;
            leaf.order_minor[slot] = spec.order.minor;
            leaf.flags[slot] = spec.flags.0;
            leaf.len = (len + 1) as u8;
            leaf.sum = leaf.sum.saturating_add(h as i64);
            leaf.parent
        };
        self.key_map.insert_if_absent(spec.key.0, leaf_id, slot, &self.leaves);
        self.total_count += 1;
        self.total_sum = self.total_sum.saturating_add(h as i64);
        if parent != NONE {
            self.refresh_ancestors_from(leaf_id, 0, parent);
        }
        true
    }

    pub(crate) fn key_at_index(&self, index: usize) -> Option<RowKey> {
        if index >= self.total_count {
            return None;
        }
        let (leaf, slot) = self.leaf_slot_at_index(index)?;
        Some(self.key_at(NodeLoc { leaf, slot: slot as u8 }))
    }

    fn leaf_slot_at_index(&self, target: usize) -> Option<(u32, usize)> {
        if self.root == NONE || target > self.total_count {
            return None;
        }
        let mut node = self.root;
        let mut h = self.root_height;
        let mut rem = target;
        while h > 0 {
            let p = &self.internals[node as usize];
            let len = p.len as usize;
            let mut chosen = len - 1;
            for i in 0..len {
                let sz = p.sizes[i] as usize;
                if rem < sz || (rem == sz && i + 1 == len) {
                    chosen = i;
                    break;
                }
                rem -= sz;
            }
            node = p.children[chosen];
            h -= 1;
        }
        Some((node, rem))
    }

    pub(crate) fn remove_single(&mut self, key: RowKey) -> bool {
        let Some((leaf_id, slot_u8)) = self.key_map.get(key.0, &self.leaves) else { return false };
        let slot = slot_u8 as usize;
        let len = self.leaves[leaf_id as usize].len as usize;
        if self.root_height == 0 && leaf_id == self.root {
            self.key_map.remove(key.0, &self.leaves);
            if len == 1 {
                self.free_leaf(leaf_id);
                self.set_subtree(Subtree::EMPTY);
                return true;
            }
            let removed_h = self.leaves[leaf_id as usize].heights[slot] as i64;
            for i in slot..(len - 1) {
                let k = self.leaves[leaf_id as usize].keys[i + 1];
                {
                    let leaf = &mut self.leaves[leaf_id as usize];
                    leaf.keys[i] = k;
                    leaf.heights[i] = leaf.heights[i + 1];
                    leaf.order_major[i] = leaf.order_major[i + 1];
                    leaf.order_minor[i] = leaf.order_minor[i + 1];
                    leaf.flags[i] = leaf.flags[i + 1];
                }
                self.key_map.set_existing(k, leaf_id, i, &self.leaves);
            }
            let leaf = &mut self.leaves[leaf_id as usize];
            leaf.len = (len - 1) as u8;
            leaf.sum = leaf.sum.saturating_sub(removed_h);
            self.total_count -= 1;
            self.total_sum = self.total_sum.saturating_sub(removed_h);
            return true;
        }
        if len > LEAF_MIN {
            self.key_map.remove(key.0, &self.leaves);
            let removed_h = self.leaves[leaf_id as usize].heights[slot] as i64;
            for i in slot..(len - 1) {
                let k = self.leaves[leaf_id as usize].keys[i + 1];
                {
                    let leaf = &mut self.leaves[leaf_id as usize];
                    leaf.keys[i] = k;
                    leaf.heights[i] = leaf.heights[i + 1];
                    leaf.order_major[i] = leaf.order_major[i + 1];
                    leaf.order_minor[i] = leaf.order_minor[i + 1];
                    leaf.flags[i] = leaf.flags[i + 1];
                }
                self.key_map.set_existing(k, leaf_id, i, &self.leaves);
            }
            let leaf = &mut self.leaves[leaf_id as usize];
            leaf.len = (len - 1) as u8;
            leaf.sum = leaf.sum.saturating_sub(removed_h);
            let parent = leaf.parent;
            self.total_count -= 1;
            self.total_sum = self.total_sum.saturating_sub(removed_h);
            self.refresh_ancestors_from(leaf_id, 0, parent);
            return true;
        }
        let idx = self.index_of(NodeLoc { leaf: leaf_id, slot: slot_u8 });
        self.remove_range(idx, idx + 1);
        true
    }

    pub(crate) fn remove_range(&mut self, lower: usize, upper: usize) {
        let from = lower.min(self.total_count);
        let to = upper.max(from).min(self.total_count);
        if to <= from {
            return;
        }
        if from == 0 && to == self.total_count {
            self.remove_all();
            return;
        }
        if to == from + 1 {
            if let Some((leaf_id, slot)) = self.leaf_slot_at_index(from) {
                let len = self.leaves[leaf_id as usize].len as usize;
                if slot < len && ((self.root_height == 0 && leaf_id == self.root) || len > LEAF_MIN) {
                    let key = RowKey(self.leaves[leaf_id as usize].keys[slot]);
                    self.remove_single(key);
                    return;
                }
            }
        }
        let cur = self.as_subtree();
        let (a, bc) = self.split_tree(cur, from);
        let (b, c) = self.split_tree(bc, to - from);
        self.free_subtree_and_keys(b);
        let next = self.join_trees(a, c);
        self.set_subtree(next);
    }

    fn build_run(&mut self, rows: &[RowSpec], mut on_insert: impl FnMut(RowSpec)) -> (Subtree, usize) {
        let mut leaf_ids: Vec<u32> = Vec::with_capacity(rows.len().div_ceil(LEAF_CAP));
        let mut cur_leaf = NONE;
        let mut added = 0usize;
        let mut total_sum = 0i64;
        for &spec in rows {
            if cur_leaf == NONE || self.leaves[cur_leaf as usize].len as usize == LEAF_CAP {
                if self.key_map.contains(spec.key.0, &self.leaves) {
                    continue;
                }
                let next_leaf = self.alloc_leaf();
                if let Some(&prev) = leaf_ids.last() {
                    self.leaves[prev as usize].next = next_leaf;
                    self.leaves[next_leaf as usize].prev = prev;
                }
                leaf_ids.push(next_leaf);
                cur_leaf = next_leaf;
            }
            let s = self.leaves[cur_leaf as usize].len as usize;
            self.leaves[cur_leaf as usize].keys[s] = spec.key.0;
            if !self.key_map.insert_if_absent(spec.key.0, cur_leaf, s, &self.leaves) {
                continue;
            }
            on_insert(spec);
            let h = spec.height_px() as i32;
            let leaf = &mut self.leaves[cur_leaf as usize];
            leaf.heights[s] = h;
            leaf.order_major[s] = spec.order.major;
            leaf.order_minor[s] = spec.order.minor;
            leaf.flags[s] = spec.flags.0;
            leaf.len = (s + 1) as u8;
            leaf.sum = leaf.sum.saturating_add(h as i64);
            total_sum = total_sum.saturating_add(h as i64);
            added += 1;
        }
        if added == 0 {
            return (Subtree::EMPTY, 0);
        }
        if leaf_ids.len() >= 2 {
            let last_id = leaf_ids[leaf_ids.len() - 1];
            let last_len = self.leaves[last_id as usize].len as usize;
            if last_len < LEAF_MIN {
                let prev_id = leaf_ids[leaf_ids.len() - 2];
                self.rebalance_leaves(prev_id, last_id);
            }
        }
        let first_leaf = leaf_ids[0];
        let last_leaf = leaf_ids[leaf_ids.len() - 1];
        let (root, height) = self.build_internal_layers(leaf_ids);
        (Subtree { root, height, first_leaf, last_leaf, count: added, sum: total_sum }, added)
    }

    fn build_internal_layers(&mut self, mut level: Vec<u32>) -> (u32, u8) {
        let mut h = 0u8;
        while level.len() > 1 {
            let next_h = h + 1;
            let mut parents: Vec<u32> = Vec::with_capacity(level.len().div_ceil(INT_CAP));
            let mut offset = 0usize;
            while offset < level.len() {
                let remaining = level.len() - offset;
                let chunk = if remaining > INT_CAP && remaining < INT_CAP + INT_MIN {
                    remaining / 2
                } else {
                    remaining.min(INT_CAP)
                };
                let pid = self.alloc_internal(next_h);
                for i in 0..chunk {
                    let child = level[offset + i];
                    let (sum, size, max_ord) = self.node_summary(child, h);
                    self.set_child_parent(child, h, pid);
                    let p = &mut self.internals[pid as usize];
                    p.children[i] = child;
                    p.sums[i] = sum;
                    p.sizes[i] = size;
                    p.max_major[i] = max_ord.major;
                    p.max_minor[i] = max_ord.minor;
                }
                self.internals[pid as usize].len = chunk as u8;
                parents.push(pid);
                offset += chunk;
            }
            level = parents;
            h = next_h;
        }
        let root = level[0];
        self.set_child_parent(root, h, NONE);
        (root, h)
    }

    fn free_subtree_and_keys(&mut self, t: Subtree) {
        if t.is_empty() {
            return;
        }
        let mut leaf_id = t.first_leaf;
        while leaf_id != NONE {
            let next = self.leaves[leaf_id as usize].next;
            let len = self.leaves[leaf_id as usize].len as usize;
            let keys = self.leaves[leaf_id as usize].keys;
            for &k in &keys[..len] {
                self.key_map.remove(k, &self.leaves);
            }
            self.free_leaf(leaf_id);
            leaf_id = next;
        }
        if t.height > 0 {
            let mut stack = vec![(t.root, t.height)];
            while let Some((node, h)) = stack.pop() {
                if h > 1 {
                    let len = self.internals[node as usize].len as usize;
                    for i in 0..len {
                        stack.push((self.internals[node as usize].children[i], h - 1));
                    }
                }
                self.free_internal(node);
            }
        }
    }

    fn leftmost_leaf(&self, mut node: u32, mut h: u8) -> u32 {
        while h > 0 {
            node = self.internals[node as usize].children[0];
            h -= 1;
        }
        node
    }

    fn rightmost_leaf(&self, mut node: u32, mut h: u8) -> u32 {
        while h > 0 {
            let p = &self.internals[node as usize];
            node = p.children[p.len as usize - 1];
            h -= 1;
        }
        node
    }

    fn merge_leaves(&mut self, dst: u32, src: u32) {
        let dl = self.leaves[dst as usize].len as usize;
        let sl = self.leaves[src as usize].len as usize;
        let src_copy = self.leaves[src as usize];
        {
            let dst_leaf = &mut self.leaves[dst as usize];
            for i in 0..sl {
                dst_leaf.keys[dl + i] = src_copy.keys[i];
                dst_leaf.heights[dl + i] = src_copy.heights[i];
                dst_leaf.order_major[dl + i] = src_copy.order_major[i];
                dst_leaf.order_minor[dl + i] = src_copy.order_minor[i];
                dst_leaf.flags[dl + i] = src_copy.flags[i];
            }
            dst_leaf.len = (dl + sl) as u8;
            dst_leaf.sum = dst_leaf.sum.saturating_add(src_copy.sum);
            dst_leaf.next = src_copy.next;
        }
        for i in 0..sl {
            self.key_map.set_existing(src_copy.keys[i], dst, dl + i, &self.leaves);
        }
        if src_copy.next != NONE {
            self.leaves[src_copy.next as usize].prev = dst;
        }
        self.free_leaf(src);
    }

    fn prepend_leaf(&mut self, src: u32, dst: u32) {
        let sl = self.leaves[src as usize].len as usize;
        let dl = self.leaves[dst as usize].len as usize;
        let src_copy = self.leaves[src as usize];
        for i in (0..dl).rev() {
            let k = self.leaves[dst as usize].keys[i];
            {
                let dst_leaf = &mut self.leaves[dst as usize];
                dst_leaf.keys[i + sl] = k;
                dst_leaf.heights[i + sl] = dst_leaf.heights[i];
                dst_leaf.order_major[i + sl] = dst_leaf.order_major[i];
                dst_leaf.order_minor[i + sl] = dst_leaf.order_minor[i];
                dst_leaf.flags[i + sl] = dst_leaf.flags[i];
            }
            self.key_map.set_existing(k, dst, i + sl, &self.leaves);
        }
        {
            let dst_leaf = &mut self.leaves[dst as usize];
            for i in 0..sl {
                dst_leaf.keys[i] = src_copy.keys[i];
                dst_leaf.heights[i] = src_copy.heights[i];
                dst_leaf.order_major[i] = src_copy.order_major[i];
                dst_leaf.order_minor[i] = src_copy.order_minor[i];
                dst_leaf.flags[i] = src_copy.flags[i];
            }
            dst_leaf.len = (dl + sl) as u8;
            dst_leaf.sum = dst_leaf.sum.saturating_add(src_copy.sum);
            dst_leaf.prev = src_copy.prev;
        }
        for i in 0..sl {
            self.key_map.set_existing(src_copy.keys[i], dst, i, &self.leaves);
        }
        if src_copy.prev != NONE {
            self.leaves[src_copy.prev as usize].next = dst;
        }
        self.free_leaf(src);
    }

    fn rebalance_leaves(&mut self, left_id: u32, right_id: u32) {
        let ll = self.leaves[left_id as usize].len as usize;
        let rl = self.leaves[right_id as usize].len as usize;
        let total = ll + rl;
        let target_l = total / 2;
        if target_l == ll {
            return;
        }
        if target_l < ll {
            let move_cnt = ll - target_l;
            let left_copy = self.leaves[left_id as usize];
            for i in (0..rl).rev() {
                let k = self.leaves[right_id as usize].keys[i];
                {
                    let r = &mut self.leaves[right_id as usize];
                    r.keys[i + move_cnt] = k;
                    r.heights[i + move_cnt] = r.heights[i];
                    r.order_major[i + move_cnt] = r.order_major[i];
                    r.order_minor[i + move_cnt] = r.order_minor[i];
                    r.flags[i + move_cnt] = r.flags[i];
                }
                self.key_map.set_existing(k, right_id, i + move_cnt, &self.leaves);
            }
            {
                let r = &mut self.leaves[right_id as usize];
                for i in 0..move_cnt {
                    r.keys[i] = left_copy.keys[target_l + i];
                    r.heights[i] = left_copy.heights[target_l + i];
                    r.order_major[i] = left_copy.order_major[target_l + i];
                    r.order_minor[i] = left_copy.order_minor[target_l + i];
                    r.flags[i] = left_copy.flags[target_l + i];
                }
                r.len = (rl + move_cnt) as u8;
                r.recompute_sum();
            }
            for i in 0..move_cnt {
                self.key_map.set_existing(left_copy.keys[target_l + i], right_id, i, &self.leaves);
            }
            let l = &mut self.leaves[left_id as usize];
            l.len = target_l as u8;
            l.recompute_sum();
        } else {
            let move_cnt = target_l - ll;
            let right_copy = self.leaves[right_id as usize];
            {
                let l = &mut self.leaves[left_id as usize];
                for i in 0..move_cnt {
                    l.keys[ll + i] = right_copy.keys[i];
                    l.heights[ll + i] = right_copy.heights[i];
                    l.order_major[ll + i] = right_copy.order_major[i];
                    l.order_minor[ll + i] = right_copy.order_minor[i];
                    l.flags[ll + i] = right_copy.flags[i];
                }
                l.len = target_l as u8;
                l.recompute_sum();
            }
            for i in 0..move_cnt {
                self.key_map.set_existing(right_copy.keys[i], left_id, ll + i, &self.leaves);
            }
            let new_rl = rl - move_cnt;
            for i in 0..new_rl {
                let k = right_copy.keys[move_cnt + i];
                {
                    let r = &mut self.leaves[right_id as usize];
                    r.keys[i] = k;
                    r.heights[i] = right_copy.heights[move_cnt + i];
                    r.order_major[i] = right_copy.order_major[move_cnt + i];
                    r.order_minor[i] = right_copy.order_minor[move_cnt + i];
                    r.flags[i] = right_copy.flags[move_cnt + i];
                }
                self.key_map.set_existing(k, right_id, i, &self.leaves);
            }
            let r = &mut self.leaves[right_id as usize];
            r.len = new_rl as u8;
            r.recompute_sum();
        }
    }

    fn merge_internals(&mut self, dst: u32, src: u32) {
        let dl = self.internals[dst as usize].len as usize;
        let src_copy = self.internals[src as usize];
        let sl = src_copy.len as usize;
        let child_h = src_copy.height - 1;
        for i in 0..sl {
            self.set_child_parent(src_copy.children[i], child_h, dst);
        }
        let d = &mut self.internals[dst as usize];
        for i in 0..sl {
            d.children[dl + i] = src_copy.children[i];
            d.sums[dl + i] = src_copy.sums[i];
            d.sizes[dl + i] = src_copy.sizes[i];
            d.max_major[dl + i] = src_copy.max_major[i];
            d.max_minor[dl + i] = src_copy.max_minor[i];
        }
        d.len = (dl + sl) as u8;
        self.free_internal(src);
    }

    fn prepend_internal(&mut self, src: u32, dst: u32) {
        let src_copy = self.internals[src as usize];
        let sl = src_copy.len as usize;
        let dl = self.internals[dst as usize].len as usize;
        let child_h = src_copy.height - 1;
        for i in 0..sl {
            self.set_child_parent(src_copy.children[i], child_h, dst);
        }
        let d = &mut self.internals[dst as usize];
        for i in (0..dl).rev() {
            d.children[i + sl] = d.children[i];
            d.sums[i + sl] = d.sums[i];
            d.sizes[i + sl] = d.sizes[i];
            d.max_major[i + sl] = d.max_major[i];
            d.max_minor[i + sl] = d.max_minor[i];
        }
        for i in 0..sl {
            d.children[i] = src_copy.children[i];
            d.sums[i] = src_copy.sums[i];
            d.sizes[i] = src_copy.sizes[i];
            d.max_major[i] = src_copy.max_major[i];
            d.max_minor[i] = src_copy.max_minor[i];
        }
        d.len = (dl + sl) as u8;
        self.free_internal(src);
    }

    fn rebalance_internals(&mut self, left_id: u32, right_id: u32) {
        let ll = self.internals[left_id as usize].len as usize;
        let rl = self.internals[right_id as usize].len as usize;
        let child_h = self.internals[left_id as usize].height - 1;
        let total = ll + rl;
        let target_l = total / 2;
        if target_l == ll {
            return;
        }
        if target_l < ll {
            let move_cnt = ll - target_l;
            let lc = self.internals[left_id as usize];
            for i in 0..move_cnt {
                self.set_child_parent(lc.children[target_l + i], child_h, right_id);
            }
            let r = &mut self.internals[right_id as usize];
            for i in (0..rl).rev() {
                r.children[i + move_cnt] = r.children[i];
                r.sums[i + move_cnt] = r.sums[i];
                r.sizes[i + move_cnt] = r.sizes[i];
                r.max_major[i + move_cnt] = r.max_major[i];
                r.max_minor[i + move_cnt] = r.max_minor[i];
            }
            for i in 0..move_cnt {
                r.children[i] = lc.children[target_l + i];
                r.sums[i] = lc.sums[target_l + i];
                r.sizes[i] = lc.sizes[target_l + i];
                r.max_major[i] = lc.max_major[target_l + i];
                r.max_minor[i] = lc.max_minor[target_l + i];
            }
            r.len = (rl + move_cnt) as u8;
            self.internals[left_id as usize].len = target_l as u8;
        } else {
            let move_cnt = target_l - ll;
            let rc = self.internals[right_id as usize];
            for i in 0..move_cnt {
                self.set_child_parent(rc.children[i], child_h, left_id);
            }
            let l = &mut self.internals[left_id as usize];
            for i in 0..move_cnt {
                l.children[ll + i] = rc.children[i];
                l.sums[ll + i] = rc.sums[i];
                l.sizes[ll + i] = rc.sizes[i];
                l.max_major[ll + i] = rc.max_major[i];
                l.max_minor[ll + i] = rc.max_minor[i];
            }
            l.len = target_l as u8;
            let new_rl = rl - move_cnt;
            let r = &mut self.internals[right_id as usize];
            for i in 0..new_rl {
                r.children[i] = rc.children[move_cnt + i];
                r.sums[i] = rc.sums[move_cnt + i];
                r.sizes[i] = rc.sizes[move_cnt + i];
                r.max_major[i] = rc.max_major[move_cnt + i];
                r.max_minor[i] = rc.max_minor[move_cnt + i];
            }
            r.len = new_rl as u8;
        }
    }

    fn refresh_ancestors_from(&mut self, mut child: u32, mut child_h: u8, mut parent: u32) {
        while parent != NONE {
            let (sum, size, max_ord) = self.node_summary(child, child_h);
            let p = &mut self.internals[parent as usize];
            if let Some(pos) = p.find_child(child) {
                p.sums[pos] = sum;
                p.sizes[pos] = size;
                p.max_major[pos] = max_ord.major;
                p.max_minor[pos] = max_ord.minor;
            }
            child = parent;
            child_h = p.height;
            parent = p.parent;
        }
    }

    fn insert_child_into_internal(
        &mut self,
        parent: u32,
        at: usize,
        child: u32,
        child_h: u8,
        root_id: u32,
        root_h: u8,
    ) -> (u32, u8) {
        let mut cur_parent = parent;
        let mut insert_at = at;
        let mut insert_child = child;
        let mut insert_child_h = child_h;
        loop {
            let (sum, size, max_ord) = self.node_summary(insert_child, insert_child_h);
            let len = self.internals[cur_parent as usize].len as usize;
            if len < INT_CAP {
                self.set_child_parent(insert_child, insert_child_h, cur_parent);
                let p = &mut self.internals[cur_parent as usize];
                for i in (insert_at..len).rev() {
                    p.children[i + 1] = p.children[i];
                    p.sums[i + 1] = p.sums[i];
                    p.sizes[i + 1] = p.sizes[i];
                    p.max_major[i + 1] = p.max_major[i];
                    p.max_minor[i + 1] = p.max_minor[i];
                }
                p.children[insert_at] = insert_child;
                p.sums[insert_at] = sum;
                p.sizes[insert_at] = size;
                p.max_major[insert_at] = max_ord.major;
                p.max_minor[insert_at] = max_ord.minor;
                p.len = (len + 1) as u8;
                let grand = p.parent;
                let ph = p.height;
                self.refresh_ancestors_from(cur_parent, ph, grand);
                return (root_id, root_h);
            }
            let p_copy = self.internals[cur_parent as usize];
            let p_h = p_copy.height;
            let mut ch = [NONE; INT_CAP + 1];
            let mut sm = [0i64; INT_CAP + 1];
            let mut sz = [0u32; INT_CAP + 1];
            let mut mj = [i64::MIN; INT_CAP + 1];
            let mut mn = [i32::MIN; INT_CAP + 1];
            for i in 0..insert_at {
                ch[i] = p_copy.children[i];
                sm[i] = p_copy.sums[i];
                sz[i] = p_copy.sizes[i];
                mj[i] = p_copy.max_major[i];
                mn[i] = p_copy.max_minor[i];
            }
            ch[insert_at] = insert_child;
            sm[insert_at] = sum;
            sz[insert_at] = size;
            mj[insert_at] = max_ord.major;
            mn[insert_at] = max_ord.minor;
            for i in insert_at..INT_CAP {
                ch[i + 1] = p_copy.children[i];
                sm[i + 1] = p_copy.sums[i];
                sz[i + 1] = p_copy.sizes[i];
                mj[i + 1] = p_copy.max_major[i];
                mn[i + 1] = p_copy.max_minor[i];
            }
            let left_len = (INT_CAP + 1) / 2;
            let right_len = (INT_CAP + 1) - left_len;
            let right_id = self.alloc_internal(p_h);
            for i in 0..left_len {
                self.set_child_parent(ch[i], p_h - 1, cur_parent);
            }
            for i in 0..right_len {
                self.set_child_parent(ch[left_len + i], p_h - 1, right_id);
            }
            {
                let lp = &mut self.internals[cur_parent as usize];
                for i in 0..left_len {
                    lp.children[i] = ch[i];
                    lp.sums[i] = sm[i];
                    lp.sizes[i] = sz[i];
                    lp.max_major[i] = mj[i];
                    lp.max_minor[i] = mn[i];
                }
                lp.len = left_len as u8;
            }
            {
                let rp = &mut self.internals[right_id as usize];
                for i in 0..right_len {
                    rp.children[i] = ch[left_len + i];
                    rp.sums[i] = sm[left_len + i];
                    rp.sizes[i] = sz[left_len + i];
                    rp.max_major[i] = mj[left_len + i];
                    rp.max_minor[i] = mn[left_len + i];
                }
                rp.len = right_len as u8;
            }
            let grand = p_copy.parent;
            if grand == NONE {
                let new_root = self.alloc_internal(p_h + 1);
                let (lsum, lsz, lmo) = self.node_summary(cur_parent, p_h);
                let (rsum, rsz, rmo) = self.node_summary(right_id, p_h);
                self.set_child_parent(cur_parent, p_h, new_root);
                self.set_child_parent(right_id, p_h, new_root);
                let nr = &mut self.internals[new_root as usize];
                nr.children[0] = cur_parent;
                nr.sums[0] = lsum;
                nr.sizes[0] = lsz;
                nr.max_major[0] = lmo.major;
                nr.max_minor[0] = lmo.minor;
                nr.children[1] = right_id;
                nr.sums[1] = rsum;
                nr.sizes[1] = rsz;
                nr.max_major[1] = rmo.major;
                nr.max_minor[1] = rmo.minor;
                nr.len = 2;
                return (new_root, p_h + 1);
            }
            let (lsum, lsz, lmo) = self.node_summary(cur_parent, p_h);
            let pos = self.internals[grand as usize].find_child(cur_parent).unwrap_or(0);
            {
                let gp = &mut self.internals[grand as usize];
                gp.sums[pos] = lsum;
                gp.sizes[pos] = lsz;
                gp.max_major[pos] = lmo.major;
                gp.max_minor[pos] = lmo.minor;
            }
            cur_parent = grand;
            insert_at = pos + 1;
            insert_child = right_id;
            insert_child_h = p_h;
        }
    }

    fn join_trees(&mut self, a: Subtree, b: Subtree) -> Subtree {
        if a.is_empty() {
            return b;
        }
        if b.is_empty() {
            return a;
        }
        self.leaves[a.last_leaf as usize].next = b.first_leaf;
        self.leaves[b.first_leaf as usize].prev = a.last_leaf;
        let res_count = a.count + b.count;
        let res_sum = a.sum.saturating_add(b.sum);
        if a.height == b.height {
            if a.height == 0 {
                let la = self.leaves[a.root as usize].len as usize;
                let lb = self.leaves[b.root as usize].len as usize;
                if la + lb <= LEAF_CAP {
                    self.merge_leaves(a.root, b.root);
                    self.leaves[a.root as usize].parent = NONE;
                    return Subtree {
                        root: a.root,
                        height: 0,
                        first_leaf: a.root,
                        last_leaf: a.root,
                        count: res_count,
                        sum: res_sum,
                    };
                }
                if la < LEAF_MIN || lb < LEAF_MIN {
                    self.rebalance_leaves(a.root, b.root);
                }
                let root = self.make_pair_root(a.root, b.root, 0);
                return Subtree {
                    root,
                    height: 1,
                    first_leaf: a.first_leaf,
                    last_leaf: b.last_leaf,
                    count: res_count,
                    sum: res_sum,
                };
            }
            let la = self.internals[a.root as usize].len as usize;
            let lb = self.internals[b.root as usize].len as usize;
            if la + lb <= INT_CAP {
                self.merge_internals(a.root, b.root);
                self.internals[a.root as usize].parent = NONE;
                return Subtree {
                    root: a.root,
                    height: a.height,
                    first_leaf: a.first_leaf,
                    last_leaf: b.last_leaf,
                    count: res_count,
                    sum: res_sum,
                };
            }
            if la < INT_MIN || lb < INT_MIN {
                self.rebalance_internals(a.root, b.root);
            }
            let root = self.make_pair_root(a.root, b.root, a.height);
            return Subtree {
                root,
                height: a.height + 1,
                first_leaf: a.first_leaf,
                last_leaf: b.last_leaf,
                count: res_count,
                sum: res_sum,
            };
        }
        if a.height > b.height {
            let mut p = a.root;
            while self.internals[p as usize].height > b.height + 1 {
                let len = self.internals[p as usize].len as usize;
                p = self.internals[p as usize].children[len - 1];
            }
            let last_pos = self.internals[p as usize].len as usize - 1;
            let last_c = self.internals[p as usize].children[last_pos];
            if b.height == 0 {
                let lc_len = self.leaves[last_c as usize].len as usize;
                let b_len = self.leaves[b.root as usize].len as usize;
                if lc_len + b_len <= LEAF_CAP {
                    self.merge_leaves(last_c, b.root);
                    self.refresh_ancestors_from(last_c, 0, p);
                    return Subtree {
                        root: a.root,
                        height: a.height,
                        first_leaf: a.first_leaf,
                        last_leaf: last_c,
                        count: res_count,
                        sum: res_sum,
                    };
                }
                if b_len < LEAF_MIN {
                    self.rebalance_leaves(last_c, b.root);
                    self.refresh_ancestors_from(last_c, 0, p);
                }
                let (new_root, new_h) = self.insert_child_into_internal(p, last_pos + 1, b.root, 0, a.root, a.height);
                return Subtree {
                    root: new_root,
                    height: new_h,
                    first_leaf: a.first_leaf,
                    last_leaf: b.last_leaf,
                    count: res_count,
                    sum: res_sum,
                };
            }
            let lc_len = self.internals[last_c as usize].len as usize;
            let b_len = self.internals[b.root as usize].len as usize;
            if lc_len + b_len <= INT_CAP {
                self.merge_internals(last_c, b.root);
                self.refresh_ancestors_from(last_c, b.height, p);
                return Subtree {
                    root: a.root,
                    height: a.height,
                    first_leaf: a.first_leaf,
                    last_leaf: b.last_leaf,
                    count: res_count,
                    sum: res_sum,
                };
            }
            if b_len < INT_MIN {
                self.rebalance_internals(last_c, b.root);
                self.refresh_ancestors_from(last_c, b.height, p);
            }
            let (new_root, new_h) =
                self.insert_child_into_internal(p, last_pos + 1, b.root, b.height, a.root, a.height);
            return Subtree {
                root: new_root,
                height: new_h,
                first_leaf: a.first_leaf,
                last_leaf: b.last_leaf,
                count: res_count,
                sum: res_sum,
            };
        }
        let mut p = b.root;
        while self.internals[p as usize].height > a.height + 1 {
            p = self.internals[p as usize].children[0];
        }
        let first_c = self.internals[p as usize].children[0];
        if a.height == 0 {
            let fc_len = self.leaves[first_c as usize].len as usize;
            let a_len = self.leaves[a.root as usize].len as usize;
            if a_len + fc_len <= LEAF_CAP {
                self.prepend_leaf(a.root, first_c);
                self.refresh_ancestors_from(first_c, 0, p);
                return Subtree {
                    root: b.root,
                    height: b.height,
                    first_leaf: first_c,
                    last_leaf: b.last_leaf,
                    count: res_count,
                    sum: res_sum,
                };
            }
            if a_len < LEAF_MIN {
                self.rebalance_leaves(a.root, first_c);
                self.refresh_ancestors_from(first_c, 0, p);
            }
            let (new_root, new_h) = self.insert_child_into_internal(p, 0, a.root, 0, b.root, b.height);
            return Subtree {
                root: new_root,
                height: new_h,
                first_leaf: a.first_leaf,
                last_leaf: b.last_leaf,
                count: res_count,
                sum: res_sum,
            };
        }
        let fc_len = self.internals[first_c as usize].len as usize;
        let a_len = self.internals[a.root as usize].len as usize;
        if a_len + fc_len <= INT_CAP {
            self.prepend_internal(a.root, first_c);
            self.refresh_ancestors_from(first_c, a.height, p);
            return Subtree {
                root: b.root,
                height: b.height,
                first_leaf: a.first_leaf,
                last_leaf: b.last_leaf,
                count: res_count,
                sum: res_sum,
            };
        }
        if a_len < INT_MIN {
            self.rebalance_internals(a.root, first_c);
            self.refresh_ancestors_from(first_c, a.height, p);
        }
        let (new_root, new_h) = self.insert_child_into_internal(p, 0, a.root, a.height, b.root, b.height);
        Subtree {
            root: new_root,
            height: new_h,
            first_leaf: a.first_leaf,
            last_leaf: b.last_leaf,
            count: res_count,
            sum: res_sum,
        }
    }

    fn make_pair_root(&mut self, left: u32, right: u32, child_h: u8) -> u32 {
        let root = self.alloc_internal(child_h + 1);
        let (lsum, lsz, lmo) = self.node_summary(left, child_h);
        let (rsum, rsz, rmo) = self.node_summary(right, child_h);
        self.set_child_parent(left, child_h, root);
        self.set_child_parent(right, child_h, root);
        let r = &mut self.internals[root as usize];
        r.children[0] = left;
        r.sums[0] = lsum;
        r.sizes[0] = lsz;
        r.max_major[0] = lmo.major;
        r.max_minor[0] = lmo.minor;
        r.children[1] = right;
        r.sums[1] = rsum;
        r.sizes[1] = rsz;
        r.max_major[1] = rmo.major;
        r.max_minor[1] = rmo.minor;
        r.len = 2;
        root
    }

    fn slice_to_subtree(&mut self, p: &Internal, from: usize, to: usize, first_leaf: u32, last_leaf: u32) -> Subtree {
        let count_children = to - from;
        if count_children == 0 {
            return Subtree::EMPTY;
        }
        let child_h = p.height - 1;
        if count_children == 1 {
            let c = p.children[from];
            self.set_child_parent(c, child_h, NONE);
            return Subtree {
                root: c,
                height: child_h,
                first_leaf,
                last_leaf,
                count: p.sizes[from] as usize,
                sum: p.sums[from],
            };
        }
        let nid = self.alloc_internal(p.height);
        let mut total_count = 0usize;
        let mut total_sum = 0i64;
        for i in 0..count_children {
            let src_i = from + i;
            let c = p.children[src_i];
            self.set_child_parent(c, child_h, nid);
            total_count += p.sizes[src_i] as usize;
            total_sum = total_sum.saturating_add(p.sums[src_i]);
            let dst = &mut self.internals[nid as usize];
            dst.children[i] = c;
            dst.sums[i] = p.sums[src_i];
            dst.sizes[i] = p.sizes[src_i];
            dst.max_major[i] = p.max_major[src_i];
            dst.max_minor[i] = p.max_minor[src_i];
        }
        self.internals[nid as usize].len = count_children as u8;
        Subtree { root: nid, height: p.height, first_leaf, last_leaf, count: total_count, sum: total_sum }
    }

    fn split_tree(&mut self, t: Subtree, k: usize) -> (Subtree, Subtree) {
        if k == 0 {
            return (Subtree::EMPTY, t);
        }
        if k >= t.count {
            return (t, Subtree::EMPTY);
        }
        let mut left_parts: Vec<Subtree> = Vec::with_capacity(t.height as usize + 1);
        let mut right_parts: Vec<Subtree> = Vec::with_capacity(t.height as usize + 1);
        let mut cur = t;
        let mut rem = k;
        while cur.height > 0 && rem > 0 {
            let p = self.internals[cur.root as usize];
            let len = p.len as usize;
            let mut idx = 0usize;
            while idx < len {
                let sz = p.sizes[idx] as usize;
                if rem < sz {
                    break;
                }
                rem -= sz;
                idx += 1;
            }
            let child = p.children[idx];
            let child_h = p.height - 1;
            let mid_first = self.leftmost_leaf(child, child_h);
            let mid_last = self.rightmost_leaf(child, child_h);
            if idx > 0 {
                let left_last = self.leaves[mid_first as usize].prev;
                self.leaves[left_last as usize].next = NONE;
                self.leaves[mid_first as usize].prev = NONE;
                let left_sub = self.slice_to_subtree(&p, 0, idx, cur.first_leaf, left_last);
                left_parts.push(left_sub);
            }
            if idx + 1 < len {
                let right_first = self.leaves[mid_last as usize].next;
                self.leaves[mid_last as usize].next = NONE;
                self.leaves[right_first as usize].prev = NONE;
                let right_sub = self.slice_to_subtree(&p, idx + 1, len, right_first, cur.last_leaf);
                right_parts.push(right_sub);
            }
            self.free_internal(cur.root);
            self.set_child_parent(child, child_h, NONE);
            cur = Subtree {
                root: child,
                height: child_h,
                first_leaf: mid_first,
                last_leaf: mid_last,
                count: p.sizes[idx] as usize,
                sum: p.sums[idx],
            };
        }
        let (left_mid, right_mid) = if rem == 0 {
            (Subtree::EMPTY, cur)
        } else {
            let left_leaf = cur.root;
            let len = self.leaves[left_leaf as usize].len as usize;
            let right_leaf = self.alloc_leaf();
            let right_len = len - rem;
            let src = self.leaves[left_leaf as usize];
            {
                let rl = &mut self.leaves[right_leaf as usize];
                for i in 0..right_len {
                    rl.keys[i] = src.keys[rem + i];
                    rl.heights[i] = src.heights[rem + i];
                    rl.order_major[i] = src.order_major[rem + i];
                    rl.order_minor[i] = src.order_minor[rem + i];
                    rl.flags[i] = src.flags[rem + i];
                }
                rl.len = right_len as u8;
                rl.recompute_sum();
            }
            for i in 0..right_len {
                self.key_map.set_existing(src.keys[rem + i], right_leaf, i, &self.leaves);
            }
            {
                let ll = &mut self.leaves[left_leaf as usize];
                ll.len = rem as u8;
                ll.recompute_sum();
            }
            let l_sum = self.leaves[left_leaf as usize].sum;
            let r_sum = self.leaves[right_leaf as usize].sum;
            (
                Subtree {
                    root: left_leaf,
                    height: 0,
                    first_leaf: left_leaf,
                    last_leaf: left_leaf,
                    count: rem,
                    sum: l_sum,
                },
                Subtree {
                    root: right_leaf,
                    height: 0,
                    first_leaf: right_leaf,
                    last_leaf: right_leaf,
                    count: right_len,
                    sum: r_sum,
                },
            )
        };
        let mut left_acc = Subtree::EMPTY;
        for part in left_parts {
            left_acc = self.join_trees(left_acc, part);
        }
        left_acc = self.join_trees(left_acc, left_mid);
        let mut right_acc = right_mid;
        for part in right_parts.into_iter().rev() {
            right_acc = self.join_trees(right_acc, part);
        }
        (left_acc, right_acc)
    }

    #[cfg(test)]
    pub(crate) fn verify_invariants(&self) -> Result<(), String> {
        if self.root == NONE {
            if self.total_count != 0 || self.total_sum != 0 || self.first_leaf != NONE || self.last_leaf != NONE {
                return Err("empty root mismatch".into());
            }
            return Ok(());
        }
        let mut leaf_order = Vec::new();
        let mut cur = self.first_leaf;
        let mut prev = NONE;
        let mut list_count = 0usize;
        let mut list_sum = 0i64;
        while cur != NONE {
            let l = &self.leaves[cur as usize];
            if l.prev != prev {
                return Err(format!("leaf {cur} prev={} expected {prev}", l.prev));
            }
            if l.len == 0 || l.len as usize > LEAF_CAP {
                return Err(format!("leaf {cur} bad len {}", l.len));
            }
            let mut s = 0i64;
            for i in 0..l.len as usize {
                s += l.heights[i] as i64;
                if self.key_map.get(l.keys[i], &self.leaves) != Some((cur, i as u8)) {
                    return Err(format!("key_map mismatch for key {} leaf {cur} slot {i}", l.keys[i]));
                }
            }
            if s != l.sum {
                return Err(format!("leaf {cur} sum={} actual {s}", l.sum));
            }
            list_count += l.len as usize;
            list_sum += s;
            leaf_order.push(cur);
            prev = cur;
            cur = l.next;
        }
        if prev != self.last_leaf {
            return Err(format!("last_leaf={} actual {prev}", self.last_leaf));
        }
        if list_count != self.total_count || list_sum != self.total_sum || self.key_map.len() != self.total_count {
            return Err(format!(
                "total mismatch list=({list_count},{list_sum}) tree=({},{}) map={}",
                self.total_count,
                self.total_sum,
                self.key_map.len()
            ));
        }
        let mut tree_leaves = Vec::new();
        let (tsum, tsz, _) = self.verify_node(self.root, self.root_height, NONE, &mut tree_leaves)?;
        if tsz as usize != self.total_count || tsum != self.total_sum {
            return Err(format!("root summary ({tsz},{tsum}) != tree ({},{})", self.total_count, self.total_sum));
        }
        if tree_leaves != leaf_order {
            return Err(format!("leaf order mismatch tree={} list={}", tree_leaves.len(), leaf_order.len()));
        }
        Ok(())
    }

    #[cfg(test)]
    fn verify_node(
        &self,
        node: u32,
        h: u8,
        expected_parent: u32,
        out_leaves: &mut Vec<u32>,
    ) -> Result<(i64, u32, HistoryOrder), String> {
        if h == 0 {
            let l = &self.leaves[node as usize];
            if l.parent != expected_parent {
                return Err(format!("leaf {node} parent={} expected {expected_parent}", l.parent));
            }
            out_leaves.push(node);
            return Ok((l.sum, l.len as u32, l.max_order()));
        }
        let p = &self.internals[node as usize];
        if p.parent != expected_parent {
            return Err(format!("internal {node} parent={} expected {expected_parent}", p.parent));
        }
        if p.height != h {
            return Err(format!("internal {node} height={} expected {h}", p.height));
        }
        if p.len < 2 || p.len as usize > INT_CAP {
            return Err(format!("internal {node} bad len {}", p.len));
        }
        let mut sum = 0i64;
        let mut sz = 0u32;
        let mut best = HistoryOrder::new(i64::MIN, i32::MIN);
        for i in 0..p.len as usize {
            let (cs, cz, co) = self.verify_node(p.children[i], h - 1, node, out_leaves)?;
            if p.sums[i] != cs || p.sizes[i] != cz || p.max_major[i] != co.major || p.max_minor[i] != co.minor {
                return Err(format!(
                    "internal {node} slot {i} stale: stored=({},{},{:?}) actual=({cs},{cz},{co:?})",
                    p.sums[i],
                    p.sizes[i],
                    HistoryOrder::new(p.max_major[i], p.max_minor[i])
                ));
            }
            sum += cs;
            sz += cz;
            if i == 0 || co > best {
                best = co;
            }
        }
        Ok((sum, sz, best))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn btree_invariants_hold_under_splits_merges_and_ranges() {
        let mut tree = HeightTree::with_capacity(64);
        let mut rows = Vec::with_capacity(300);
        for i in 0..300i64 {
            rows.push(RowSpec::new(
                RowKey(i + 1),
                20 + (i % 7) * 15,
                RowFlags::EMPTY,
                HistoryOrder::new(i + 1, 0),
                false,
            ));
        }
        tree.replace_all(&rows);
        assert_eq!(tree.verify_invariants(), Ok(()));
        for i in (1..=300i64).step_by(3) {
            let _ = tree.remove_single(RowKey(i));
            assert_eq!(tree.verify_invariants(), Ok(()));
        }
        tree.remove_range(10, 110);
        assert_eq!(tree.verify_invariants(), Ok(()));
        let mut extra = Vec::new();
        for i in 0..80i64 {
            extra.push(RowSpec::new(RowKey(10_000 + i), 40, RowFlags::EMPTY, HistoryOrder::new(500 + i, 0), false));
        }
        tree.insert(&extra, 5, |_| {});
        assert_eq!(tree.verify_invariants(), Ok(()));
        let count = tree.count();
        tree.remove_range(0, count);
        assert_eq!(tree.verify_invariants(), Ok(()));
    }
}
