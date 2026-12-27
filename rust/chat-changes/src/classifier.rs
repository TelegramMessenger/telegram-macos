use std::collections::HashMap;
use std::hash::{Hash, Hasher};

use crate::event::{HistoryChangeEvent, HistoryChangeLocation, HistoryChanges};
use crate::fx_hash::{FxBuildHasher, FxHasher};
use crate::row::{HistoryChangeRow, HistoryChangeViewport, HistoryRowDelivery, HistoryRowDirection, HistoryRowKind};

const EMPTY_U32: u32 = u32::MAX;
const TAG_MASK: u32 = 0x7F00_0000;
const IDX_MASK: u32 = 0x00FF_FFFF;
const MAX_TAGGED_LEN: usize = 1 << 24;

#[inline(always)]
fn hash_id_u64<ID: Hash>(id: &ID) -> u64 {
    let mut h = FxHasher::default();
    id.hash(&mut h);
    h.finish()
}

#[inline(always)]
fn hash_pos(h: u64, mask: usize) -> usize {
    ((h ^ (h >> 32)) as usize) & mask
}

#[inline(always)]
fn hash_tag(h: u64) -> u32 {
    ((h >> 57) as u32) << 24
}

struct PrevIndex {
    table: Vec<u32>,
    mask: usize,
    unique: bool,
    tagged: bool,
}

impl PrevIndex {
    fn build<ID: Hash + Eq>(
        previous: &[HistoryChangeRow<ID>],
        next: &[HistoryChangeRow<ID>],
        prefix_out: &mut usize,
        diff_indices: &mut Vec<usize>,
    ) -> Self {
        let cap = (previous.len().saturating_mul(5) / 4 + 1)
            .max(8)
            .checked_next_power_of_two()
            .unwrap_or(1 << 30);
        let mask = cap - 1;
        let tagged = previous.len() < MAX_TAGGED_LEN;
        let mut table = vec![EMPTY_U32; cap];
        let mut unique_count = 0usize;
        let check_full = next.len() >= previous.len();
        let min_len = previous.len().min(next.len());
        let mut prefix_ok = true;
        let mut prefix = 0usize;
        for (index, row) in previous.iter().enumerate() {
            let h = hash_id_u64(&row.id);
            let mut pos = hash_pos(h, mask);
            if tagged {
                let tag = hash_tag(h);
                let entry = tag | (index as u32);
                loop {
                    let existing = table[pos];
                    if existing == EMPTY_U32 {
                        table[pos] = entry;
                        unique_count += 1;
                        break;
                    }
                    if (existing & TAG_MASK) == tag && previous[(existing & IDX_MASK) as usize].id == row.id {
                        table[pos] = entry;
                        break;
                    }
                    pos = (pos + 1) & mask;
                }
            } else {
                loop {
                    let existing = table[pos];
                    if existing == EMPTY_U32 {
                        table[pos] = index as u32;
                        unique_count += 1;
                        break;
                    }
                    if previous[existing as usize].id == row.id {
                        table[pos] = index as u32;
                        break;
                    }
                    pos = (pos + 1) & mask;
                }
            }
            if prefix_ok {
                if index < min_len && row.id == next[index].id {
                    prefix = index + 1;
                    if check_full {
                        let next_row = &next[index];
                        if (row.delivery == HistoryRowDelivery::Sending
                            && next_row.delivery != HistoryRowDelivery::Sending)
                            || row.group_key != next_row.group_key
                            || row.content_revision != next_row.content_revision
                            || row.attribute_revision != next_row.attribute_revision
                            || (row.height - next_row.height).abs() > HistoryChangeClassifier::HEIGHT_TOLERANCE
                        {
                            diff_indices.push(index);
                        }
                    }
                } else {
                    prefix_ok = false;
                }
            }
        }
        let unique = unique_count == previous.len();
        *prefix_out = if unique { prefix } else { 0 };
        if !unique || !check_full || prefix != previous.len() {
            diff_indices.clear();
        }
        Self { table, mask, unique, tagged }
    }

    #[inline(always)]
    fn get<ID: Hash + Eq>(&self, id: &ID, previous: &[HistoryChangeRow<ID>]) -> Option<usize> {
        let h = hash_id_u64(id);
        let mut pos = hash_pos(h, self.mask);
        if self.tagged {
            let tag = hash_tag(h);
            loop {
                let existing = self.table[pos];
                if existing == EMPTY_U32 {
                    return None;
                }
                if (existing & TAG_MASK) == tag {
                    let idx = (existing & IDX_MASK) as usize;
                    if previous[idx].id == *id {
                        return Some(idx);
                    }
                }
                pos = (pos + 1) & self.mask;
            }
        }
        loop {
            let existing = self.table[pos];
            if existing == EMPTY_U32 {
                return None;
            }
            if previous[existing as usize].id == *id {
                return Some(existing as usize);
            }
            pos = (pos + 1) & self.mask;
        }
    }
}

struct BitSet {
    words: Vec<u64>,
}

impl BitSet {
    fn empty() -> Self {
        Self { words: Vec::new() }
    }

    fn new(bits: usize) -> Self {
        Self { words: vec![0u64; bits.div_ceil(64)] }
    }

    #[inline(always)]
    fn is_set(&self, i: usize) -> bool {
        (self.words[i >> 6] & (1u64 << (i & 63))) != 0
    }

    #[inline(always)]
    fn set(&mut self, i: usize) {
        self.words[i >> 6] |= 1u64 << (i & 63);
    }

    fn set_prefix(&mut self, count: usize) {
        let full = count >> 6;
        for w in &mut self.words[..full] {
            *w = u64::MAX;
        }
        let rem = count & 63;
        if rem > 0 {
            self.words[full] |= (1u64 << rem) - 1;
        }
    }
}

pub struct HistoryChangeClassifier;

impl HistoryChangeClassifier {
    pub const HEIGHT_TOLERANCE: f64 = 0.5;

    pub fn classify<ID: Hash + Eq + Clone>(
        previous: &[HistoryChangeRow<ID>],
        next: &[HistoryChangeRow<ID>],
        viewport: &HistoryChangeViewport<ID>,
    ) -> HistoryChanges<ID> {
        if previous.is_empty() || next.is_empty() {
            if previous.is_empty() && next.is_empty() {
                return HistoryChanges::new();
            }
            return HistoryChanges {
                events: vec![HistoryChangeEvent::WindowReplaced { removed: previous.len(), inserted: next.len() }],
                arrivals: Vec::new(),
                common_count: 0,
            };
        }
        let mut builder = Builder::new(previous, next, viewport);
        builder.run()
    }
}

struct Insertions<ID> {
    live: Vec<HistoryChangeEvent<ID>>,
    pages: Vec<HistoryChangeEvent<ID>>,
    middle: Vec<HistoryChangeEvent<ID>>,
    headers: Vec<ID>,
}

impl<ID> Insertions<ID> {
    fn new() -> Self {
        Self { live: Vec::new(), pages: Vec::new(), middle: Vec::new(), headers: Vec::new() }
    }

    fn count(&self) -> usize {
        self.live.len() + self.pages.len() + self.middle.len() + 1
    }
}

struct Deletions<ID> {
    events: Vec<HistoryChangeEvent<ID>>,
    headers: Vec<ID>,
}

impl<ID> Deletions<ID> {
    fn new() -> Self {
        Self { events: Vec::new(), headers: Vec::new() }
    }

    fn count(&self) -> usize {
        self.events.len() + 1
    }
}

struct Builder<'a, ID: Hash + Eq + Clone> {
    previous: &'a [HistoryChangeRow<ID>],
    next: &'a [HistoryChangeRow<ID>],
    viewport: &'a HistoryChangeViewport<ID>,
    previous_index: PrevIndex,
    previous_unique: bool,
    initial_prefix: usize,
    prefix_diffs: Vec<usize>,
    matched_previous: BitSet,
    next_previous: Vec<u32>,
    replacements: Vec<u8>,
    has_visible: bool,
    newest_visible: usize,
    oldest_visible: usize,
    anchor_index: Option<usize>,
    changes: HistoryChanges<ID>,
}

impl<'a, ID: Hash + Eq + Clone> Builder<'a, ID> {
    fn new(
        previous: &'a [HistoryChangeRow<ID>],
        next: &'a [HistoryChangeRow<ID>],
        viewport: &'a HistoryChangeViewport<ID>,
    ) -> Self {
        let mut initial_prefix = 0usize;
        let mut prefix_diffs = Vec::new();
        let previous_index = PrevIndex::build(previous, next, &mut initial_prefix, &mut prefix_diffs);
        let previous_unique = previous_index.unique;
        Self {
            previous,
            next,
            viewport,
            previous_index,
            previous_unique,
            initial_prefix,
            prefix_diffs,
            matched_previous: BitSet::empty(),
            next_previous: Vec::new(),
            replacements: Vec::new(),
            has_visible: false,
            newest_visible: usize::MAX,
            oldest_visible: 0,
            anchor_index: None,
            changes: HistoryChanges::new(),
        }
    }

    fn run(&mut self) -> HistoryChanges<ID> {
        for id in &self.viewport.visible {
            if let Some(index) = self.previous_index.get(id, self.previous) {
                if !self.has_visible {
                    self.has_visible = true;
                    self.newest_visible = index;
                    self.oldest_visible = index;
                } else {
                    if index < self.newest_visible {
                        self.newest_visible = index;
                    }
                    if index > self.oldest_visible {
                        self.oldest_visible = index;
                    }
                }
            }
        }
        self.anchor_index = self.viewport.anchor.as_ref().and_then(|a| self.previous_index.get(a, self.previous));
        let prefix = self.initial_prefix;
        if self.previous_unique && prefix == self.previous.len() {
            return self.finish_prefix_matched();
        }
        self.matched_previous = BitSet::new(self.previous.len());
        self.next_previous = vec![EMPTY_U32; self.next.len()];
        if prefix > 0 {
            self.matched_previous.set_prefix(prefix);
            for i in 0..prefix {
                self.next_previous[i] = i as u32;
            }
            self.changes.common_count = prefix;
        }
        let any_unmatched_replaces = self.match_direct_from(prefix);
        if any_unmatched_replaces {
            self.match_replacements();
        }
        if self.changes.common_count == 0 {
            return HistoryChanges {
                events: vec![HistoryChangeEvent::WindowReplaced {
                    removed: self.previous.len(),
                    inserted: self.next.len(),
                }],
                arrivals: Vec::new(),
                common_count: 0,
            };
        }
        let mut replaced: Vec<HistoryChangeEvent<ID>> = Vec::new();
        let mut completed: Vec<ID> = Vec::new();
        let mut failed: Vec<ID> = Vec::new();
        let mut updates: Vec<HistoryChangeEvent<ID>> = Vec::new();
        let mut moved: Vec<ID> = Vec::new();
        let mut highest_previous: Option<usize> = None;
        let has_replacements = !self.replacements.is_empty();
        for index in 0..self.next.len() {
            let raw_p = self.next_previous[index];
            if raw_p == EMPTY_U32 {
                continue;
            }
            let p = raw_p as usize;
            let old_delivery = self.previous[p].delivery;
            let new_delivery = self.next[index].delivery;
            let is_replacement = has_replacements && self.replacements[index] != 0;
            if !is_replacement {
                if let Some(hp) = highest_previous {
                    if p < hp {
                        moved.push(self.next[index].id.clone());
                    } else {
                        highest_previous = Some(p);
                    }
                } else {
                    highest_previous = Some(p);
                }
            }
            if old_delivery == HistoryRowDelivery::Sending && new_delivery != HistoryRowDelivery::Sending {
                if new_delivery == HistoryRowDelivery::Failed {
                    failed.push(self.next[index].id.clone());
                } else if is_replacement || new_delivery == HistoryRowDelivery::Sent {
                    completed.push(self.next[index].id.clone());
                }
            } else if is_replacement {
                replaced.push(HistoryChangeEvent::Replaced {
                    old: self.previous[p].id.clone(),
                    new: self.next[index].id.clone(),
                    location: self.location(p),
                });
                continue;
            }
            if let Some(update) = self.update(p, index) {
                updates.push(update);
            }
        }
        let insertions = self.classify_runs(&mut replaced);
        let deletions = self.classify_deletions();
        let mut events: Vec<HistoryChangeEvent<ID>> =
            Vec::with_capacity(insertions.count() + deletions.count() + updates.len() + replaced.len() + 4);
        events.extend(insertions.live);
        Self::append_event(completed, &mut events, HistoryChangeEvent::OwnSendCompleted);
        Self::append_event(failed, &mut events, HistoryChangeEvent::OwnSendFailed);
        events.extend(insertions.pages);
        events.extend(insertions.middle);
        events.extend(replaced);
        events.extend(deletions.events);
        if !deletions.headers.is_empty() || !insertions.headers.is_empty() {
            events.push(HistoryChangeEvent::DateHeaderChanged {
                removed: deletions.headers,
                inserted: insertions.headers,
            });
        }
        events.extend(updates);
        Self::append_event(moved, &mut events, HistoryChangeEvent::Moved);
        self.changes.events = events;
        std::mem::take(&mut self.changes)
    }

    fn finish_prefix_matched(&mut self) -> HistoryChanges<ID> {
        let prev_len = self.previous.len();
        let mut completed: Vec<ID> = Vec::new();
        let mut failed: Vec<ID> = Vec::new();
        let mut updates: Vec<HistoryChangeEvent<ID>> = Vec::new();
        for &i in &self.prefix_diffs {
            let old_delivery = self.previous[i].delivery;
            let new_delivery = self.next[i].delivery;
            if old_delivery == HistoryRowDelivery::Sending && new_delivery != HistoryRowDelivery::Sending {
                if new_delivery == HistoryRowDelivery::Failed {
                    failed.push(self.next[i].id.clone());
                } else if new_delivery == HistoryRowDelivery::Sent {
                    completed.push(self.next[i].id.clone());
                }
            }
            if let Some(update) = self.update(i, i) {
                updates.push(update);
            }
        }
        let mut above: Vec<ID> = Vec::new();
        let mut headers: Vec<ID> = Vec::new();
        for index in prev_len..self.next.len() {
            let row = &self.next[index];
            if row.kind == HistoryRowKind::DateHeader {
                headers.push(row.id.clone());
            } else {
                above.push(row.id.clone());
            }
        }
        let mut events: Vec<HistoryChangeEvent<ID>> = Vec::with_capacity(updates.len() + 4);
        Self::append_event(completed, &mut events, HistoryChangeEvent::OwnSendCompleted);
        Self::append_event(failed, &mut events, HistoryChangeEvent::OwnSendFailed);
        Self::append_event(above, &mut events, HistoryChangeEvent::InsertedAbove);
        if !headers.is_empty() {
            events.push(HistoryChangeEvent::DateHeaderChanged { removed: Vec::new(), inserted: headers });
        }
        events.extend(updates);
        HistoryChanges { events, arrivals: Vec::new(), common_count: prev_len }
    }

    fn match_direct_from(&mut self, start_index: usize) -> bool {
        let unique = self.previous_unique;
        let prev_len = self.previous.len();
        let mut expected = if unique { start_index } else { prev_len };
        let mut any_unmatched_replaces = false;
        for index in start_index..self.next.len() {
            let p = if unique && expected < prev_len && self.previous[expected].id == self.next[index].id {
                expected
            } else if let Some(found) = self.previous_index.get(&self.next[index].id, self.previous) {
                found
            } else {
                expected = prev_len;
                if self.next[index].replaces.is_some() {
                    any_unmatched_replaces = true;
                }
                continue;
            };
            if self.matched_previous.is_set(p) {
                if self.next[index].replaces.is_some() {
                    any_unmatched_replaces = true;
                }
                continue;
            }
            expected = p + 1;
            self.matched_previous.set(p);
            self.next_previous[index] = p as u32;
            self.changes.common_count += 1;
        }
        any_unmatched_replaces
    }

    fn match_replacements(&mut self) {
        if self.changes.common_count >= self.next.len() {
            return;
        }
        for index in 0..self.next.len() {
            if self.next_previous[index] != EMPTY_U32 {
                continue;
            }
            let Some(ref replaces) = self.next[index].replaces else { continue };
            let Some(p) = self.previous_index.get(replaces, self.previous) else { continue };
            if self.matched_previous.is_set(p) {
                continue;
            }
            self.matched_previous.set(p);
            self.next_previous[index] = p as u32;
            if self.replacements.is_empty() {
                self.replacements = vec![0u8; self.next.len()];
            }
            self.replacements[index] = 1;
            self.changes.common_count += 1;
        }
    }

    #[inline]
    fn location(&self, p: usize) -> HistoryChangeLocation {
        if !self.previous_unique && self.viewport.visible.contains(&self.previous[p].id) {
            return HistoryChangeLocation::Visible;
        }
        if self.has_visible {
            if p < self.newest_visible {
                return HistoryChangeLocation::Below;
            }
            if p > self.oldest_visible {
                return HistoryChangeLocation::Above;
            }
            return HistoryChangeLocation::Visible;
        }
        if let Some(anchor_index) = self.anchor_index {
            return if p < anchor_index { HistoryChangeLocation::Below } else { HistoryChangeLocation::Above };
        }
        HistoryChangeLocation::Above
    }

    #[inline]
    fn update(&self, p: usize, n: usize) -> Option<HistoryChangeEvent<ID>> {
        if self.previous[p].group_key != self.next[n].group_key {
            return Some(HistoryChangeEvent::Regrouped {
                removed: Vec::new(),
                inserted: vec![self.next[n].id.clone()],
                location: self.location(p),
            });
        }
        if self.previous[p].content_revision != self.next[n].content_revision {
            return Some(HistoryChangeEvent::Edited(self.next[n].id.clone(), self.location(p)));
        }
        if (self.previous[p].height - self.next[n].height).abs() > HistoryChangeClassifier::HEIGHT_TOLERANCE {
            return Some(HistoryChangeEvent::Resized(self.next[n].id.clone(), self.location(p)));
        }
        if self.previous[p].attribute_revision != self.next[n].attribute_revision {
            return Some(HistoryChangeEvent::AttributesChanged(self.next[n].id.clone(), self.location(p)));
        }
        None
    }

    fn classify_runs(&mut self, replaced: &mut Vec<HistoryChangeEvent<ID>>) -> Insertions<ID> {
        let mut result = Insertions::new();
        if self.changes.common_count >= self.next.len() {
            return result;
        }
        let content_start =
            (0..self.next.len()).find(|&i| self.next_previous[i] != EMPTY_U32 && self.next[i].is_content());
        let newest_content: isize = content_start
            .or_else(|| (0..self.next.len()).find(|&i| self.next_previous[i] != EMPTY_U32))
            .map_or(isize::MAX, |i| i as isize);
        let oldest_content: isize = (0..self.next.len())
            .rev()
            .find(|&i| self.next_previous[i] != EMPTY_U32 && (content_start.is_none() || self.next[i].is_content()))
            .map_or(isize::MIN, |i| i as isize);
        let mut consumed_next: Vec<u8> = Vec::new();
        let mut incoming: Vec<ID> = Vec::new();
        let mut outgoing: Vec<ID> = Vec::new();
        let mut sending: Vec<ID> = Vec::new();
        let mut below: Vec<ID> = Vec::new();
        let mut above: Vec<ID> = Vec::new();
        let mut cursor = 0usize;
        while cursor < self.next.len() {
            if self.next_previous[cursor] != EMPTY_U32 {
                cursor += 1;
                continue;
            }
            let start = cursor;
            while cursor < self.next.len() && self.next_previous[cursor] == EMPTY_U32 {
                cursor += 1;
            }
            let end = cursor - 1;
            let newer: isize = if start > 0 { self.next_previous[start - 1] as isize } else { -1 };
            let older: isize = if cursor < self.next.len() {
                self.next_previous[cursor] as isize
            } else {
                self.previous.len() as isize
            };
            self.swap_placeholders(start, end, newer, older, &mut consumed_next, replaced);
            let has_consumed = !consumed_next.is_empty();
            let at_live_edge = (start as isize) < newest_content && self.viewport.contains_newest;
            let mut ids: Vec<ID> = Vec::new();
            for index in start..=end {
                if has_consumed && consumed_next[index] != 0 {
                    continue;
                }
                let row = &self.next[index];
                if row.kind == HistoryRowKind::DateHeader {
                    result.headers.push(row.id.clone());
                } else if !at_live_edge || row.kind == HistoryRowKind::Separator {
                    ids.push(row.id.clone());
                } else if row.direction == HistoryRowDirection::Outgoing {
                    if row.delivery == HistoryRowDelivery::Sending {
                        sending.push(row.id.clone());
                    } else {
                        outgoing.push(row.id.clone());
                    }
                } else {
                    incoming.push(row.id.clone());
                }
            }
            if ids.is_empty() {
                continue;
            }
            if (start as isize) < newest_content && !at_live_edge {
                below.extend(ids);
            } else if (end as isize) > oldest_content {
                above.extend(ids);
            } else {
                result.middle.push(HistoryChangeEvent::Inserted(ids, self.run_location(newer, older)));
            }
        }
        let mut arrivals = Vec::with_capacity(sending.len() + outgoing.len() + incoming.len());
        arrivals.extend(sending.iter().cloned());
        arrivals.extend(outgoing.iter().cloned());
        arrivals.extend(incoming.iter().cloned());
        Self::append_event(sending, &mut result.live, HistoryChangeEvent::OwnSendStarted);
        Self::append_event(outgoing, &mut result.live, |ids| {
            HistoryChangeEvent::AppendedAtBottom(ids, HistoryRowDirection::Outgoing)
        });
        Self::append_event(incoming, &mut result.live, |ids| {
            HistoryChangeEvent::AppendedAtBottom(ids, HistoryRowDirection::Incoming)
        });
        Self::append_event(below, &mut result.pages, HistoryChangeEvent::InsertedBelow);
        Self::append_event(above, &mut result.pages, HistoryChangeEvent::InsertedAbove);
        self.changes.arrivals = arrivals;
        result
    }

    #[inline]
    fn append_event(
        ids: Vec<ID>,
        events: &mut Vec<HistoryChangeEvent<ID>>,
        make_event: impl FnOnce(Vec<ID>) -> HistoryChangeEvent<ID>,
    ) {
        if !ids.is_empty() {
            events.push(make_event(ids));
        }
    }

    #[inline]
    fn run_location(&self, newer: isize, older: isize) -> HistoryChangeLocation {
        let prev_len = self.previous.len() as isize;
        let newer_loc = if newer >= 0 && newer < prev_len { Some(self.location(newer as usize)) } else { None };
        let older_loc = if older >= 0 && older < prev_len { Some(self.location(older as usize)) } else { None };
        if newer_loc == Some(HistoryChangeLocation::Visible) || older_loc == Some(HistoryChangeLocation::Visible) {
            return HistoryChangeLocation::Visible;
        }
        if newer_loc == Some(HistoryChangeLocation::Above) || older_loc == Some(HistoryChangeLocation::Above) {
            return HistoryChangeLocation::Above;
        }
        if newer_loc == Some(HistoryChangeLocation::Below) || older_loc == Some(HistoryChangeLocation::Below) {
            return HistoryChangeLocation::Below;
        }
        HistoryChangeLocation::Visible
    }

    fn swap_placeholders(
        &mut self,
        start: usize,
        end: usize,
        newer: isize,
        older: isize,
        consumed_next: &mut Vec<u8>,
        replaced: &mut Vec<HistoryChangeEvent<ID>>,
    ) {
        if newer < -1 || older > self.previous.len() as isize || newer + 1 >= older {
            return;
        }
        let mut removed_group: Vec<ID> = Vec::new();
        let mut inserted_group: Vec<ID> = Vec::new();
        let mut matched_groups: HashMap<i64, bool, FxBuildHasher> = HashMap::with_hasher(FxBuildHasher::default());
        let mut group_location: Option<HistoryChangeLocation> = None;
        let mut rows_by_group: Option<HashMap<i64, Vec<usize>, FxBuildHasher>> = None;
        let mut candidate = start;
        let p_start = (newer + 1) as usize;
        let p_end = older as usize;
        for p in p_start..p_end {
            if self.matched_previous.is_set(p) {
                continue;
            }
            if self.previous[p].kind == HistoryRowKind::Placeholder {
                while candidate <= end
                    && ((!consumed_next.is_empty() && consumed_next[candidate] != 0)
                        || self.next[candidate].kind == HistoryRowKind::DateHeader)
                {
                    candidate += 1;
                }
                if candidate > end {
                    continue;
                }
                self.matched_previous.set(p);
                if consumed_next.is_empty() {
                    *consumed_next = vec![0u8; self.next.len()];
                }
                consumed_next[candidate] = 1;
                replaced.push(HistoryChangeEvent::Replaced {
                    old: self.previous[p].id.clone(),
                    new: self.next[candidate].id.clone(),
                    location: self.location(p),
                });
                candidate += 1;
                continue;
            }
            let Some(key) = self.previous[p].group_key else { continue };
            let matched = if let Some(&m) = matched_groups.get(&key) {
                m
            } else {
                let indexed = end - start + 1 >= 64 && matched_groups.len() >= 8;
                let before = inserted_group.len();
                if indexed {
                    let map = rows_by_group.get_or_insert_with(|| {
                        let mut m: HashMap<i64, Vec<usize>, FxBuildHasher> =
                            HashMap::with_hasher(FxBuildHasher::default());
                        for idx in start..=end {
                            if let Some(gk) = self.next[idx].group_key {
                                m.entry(gk).or_default().push(idx);
                            }
                        }
                        m
                    });
                    if let Some(positions) = map.get(&key) {
                        for &index in positions {
                            if !consumed_next.is_empty() && consumed_next[index] != 0 {
                                continue;
                            }
                            if consumed_next.is_empty() {
                                *consumed_next = vec![0u8; self.next.len()];
                            }
                            consumed_next[index] = 1;
                            inserted_group.push(self.next[index].id.clone());
                        }
                    }
                } else {
                    for index in start..=end {
                        if (!consumed_next.is_empty() && consumed_next[index] != 0)
                            || self.next[index].group_key != Some(key)
                        {
                            continue;
                        }
                        if consumed_next.is_empty() {
                            *consumed_next = vec![0u8; self.next.len()];
                        }
                        consumed_next[index] = 1;
                        inserted_group.push(self.next[index].id.clone());
                    }
                }
                let ok = inserted_group.len() != before;
                matched_groups.insert(key, ok);
                ok
            };
            if !matched {
                continue;
            }
            self.matched_previous.set(p);
            removed_group.push(self.previous[p].id.clone());
            if group_location.is_none() {
                group_location = Some(self.location(p));
            }
        }
        if let Some(loc) = group_location {
            replaced.push(HistoryChangeEvent::Regrouped {
                removed: removed_group,
                inserted: inserted_group,
                location: loc,
            });
        }
    }

    fn classify_deletions(&self) -> Deletions<ID> {
        let mut result = Deletions::new();
        if self.changes.common_count >= self.previous.len() {
            return result;
        }
        let mut visible: Vec<ID> = Vec::new();
        let mut above: Vec<ID> = Vec::new();
        let mut below: Vec<ID> = Vec::new();
        for p in 0..self.previous.len() {
            if self.matched_previous.is_set(p) {
                continue;
            }
            if self.previous[p].kind == HistoryRowKind::DateHeader {
                result.headers.push(self.previous[p].id.clone());
                continue;
            }
            match self.location(p) {
                HistoryChangeLocation::Visible => visible.push(self.previous[p].id.clone()),
                HistoryChangeLocation::Above => above.push(self.previous[p].id.clone()),
                HistoryChangeLocation::Below => below.push(self.previous[p].id.clone()),
            }
        }
        Self::append_event(visible, &mut result.events, |ids| {
            HistoryChangeEvent::Deleted(ids, HistoryChangeLocation::Visible)
        });
        Self::append_event(below, &mut result.events, |ids| {
            HistoryChangeEvent::Deleted(ids, HistoryChangeLocation::Below)
        });
        Self::append_event(above, &mut result.events, |ids| {
            HistoryChangeEvent::Deleted(ids, HistoryChangeLocation::Above)
        });
        result
    }
}
