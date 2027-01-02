use std::collections::{HashMap, HashSet};
use std::hash::{BuildHasherDefault, Hasher};

use crate::{
    ChangeLocation, HistoryOrder, InsertPoint, PixelScale, PositionEngine, PositionTransaction, Px, RowFlags,
    RowGeometry, RowKey, RowOp, RowSpec,
};

#[derive(Clone, Copy, Debug)]
pub struct WindowRow {
    pub key: RowKey,
    pub height_px: Px,
    pub flags: RowFlags,
    pub order: Option<HistoryOrder>,
    pub location: ChangeLocation,
}

/// Multiplicative hasher for the small integer keys of one row window (never chosen by a remote party).
#[derive(Default)]
struct KeyHasher(u64);

impl Hasher for KeyHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.0 = (self.0.rotate_left(8) ^ u64::from(byte)).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        }
    }

    #[inline]
    fn write_i64(&mut self, value: i64) {
        self.0 = (self.0.rotate_left(5) ^ value as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
    }

    #[inline]
    fn finish(&self) -> u64 {
        self.0 ^ self.0 >> 32
    }
}

type Quick = BuildHasherDefault<KeyHasher>;

const INITIAL_ORDER: HistoryOrder = HistoryOrder::new(i64::MIN / 2, 0);

impl WindowRow {
    fn spec(self, previous: &mut HistoryOrder, arrival: bool) -> RowSpec {
        *previous = self.order.unwrap_or_else(|| HistoryOrder::new(previous.major, previous.minor.wrapping_add(1)));
        RowSpec::new(self.key, self.height_px, self.flags, *previous, arrival)
    }
}

#[derive(Default)]
pub struct RowChanges {
    pub count: usize,
    pub removed: Vec<RowKey>,
    pub inserted: Vec<(usize, WindowRow)>,
    pub updated: Vec<(RowKey, Px, ChangeLocation)>,
}

pub enum RowWindow {
    Full(Vec<WindowRow>),
    Changes(RowChanges),
}

struct Difference {
    removed: Vec<RowKey>,
    last_common: Option<usize>,
    reordered: bool,
}

fn difference(geometry: &RowGeometry, rows: &mut Vec<WindowRow>) -> Difference {
    let first = geometry.first();
    if let Some(first) = first.as_ref().filter(|_| geometry.count() == rows.len()) {
        let mut incoming = rows.iter();
        let mut matches = true;
        geometry.walk_keys(first, |key, _| {
            matches = incoming.next().is_some_and(|row| row.key == key);
            matches
        });
        if matches && incoming.len() == 0 {
            return Difference { removed: Vec::new(), last_common: rows.len().checked_sub(1), reordered: false };
        }
    }
    let mut keys = HashSet::with_capacity_and_hasher(rows.len(), Quick::default());
    let mut last_index = None;
    let mut last_common = None;
    let mut reordered = false;
    rows.retain(|row| {
        if !keys.insert(row.key) {
            return false;
        }
        if let Some(index) = geometry.index(row.key) {
            reordered |= last_index.is_some_and(|last| index < last);
            last_index = Some(index);
            last_common = Some(keys.len() - 1);
        }
        true
    });
    let mut removed = Vec::new();
    if let Some(first) = first {
        geometry.walk_keys(&first, |key, _| {
            if !keys.contains(&key) {
                removed.push(key);
            }
            true
        });
    }
    Difference { removed, last_common, reordered }
}

pub fn plan(
    engine: &PositionEngine,
    tx: &mut PositionTransaction,
    rows: RowWindow,
    allow_arrivals: bool,
) -> Option<Vec<RowKey>> {
    tx.ops.clear();
    if engine.skips_rows(tx) {
        return Some(Vec::new());
    }
    let scale = engine.lines().scale;
    let next_scale = tx.lines.map_or(scale, |lines| lines.scale);
    let arrivals = allow_arrivals && tx.window?.contains_newest;
    let removed = match rows {
        RowWindow::Full(rows) => Some(full(engine.geometry(), scale, next_scale, rows, arrivals, &mut tx.ops)),
        RowWindow::Changes(changes) if scale == next_scale => {
            incremental(engine.geometry(), changes, arrivals, &mut tx.ops)
        }
        RowWindow::Changes(_) => None,
    };
    if removed.is_none() {
        tx.ops.clear();
    }
    removed
}

fn full(
    geometry: &RowGeometry,
    scale: PixelScale,
    next_scale: PixelScale,
    mut rows: Vec<WindowRow>,
    arrivals: bool,
    ops: &mut Vec<RowOp>,
) -> Vec<RowKey> {
    let Difference { removed, last_common, reordered } = difference(geometry, &mut rows);
    let mut order = INITIAL_ORDER;
    if !rows.is_empty() && (last_common.is_none() || reordered) {
        ops.push(RowOp::ReplaceWindow(rows.into_iter().map(|row| row.spec(&mut order, false)).collect()));
        return removed;
    }
    if !removed.is_empty() {
        ops.push(RowOp::Delete(removed.clone()));
    }
    let mut at = InsertPoint::Start;
    let mut run = Vec::new();
    let mut updates = Vec::new();
    for (position, row) in rows.into_iter().enumerate() {
        let arrival = arrivals && last_common.is_some_and(|last| position > last);
        let spec = row.spec(&mut order, arrival);
        let Some((height, previous_order)) = geometry.height_and_order(row.key) else {
            run.push(spec);
            continue;
        };
        if !run.is_empty() {
            ops.push(RowOp::Insert { rows: std::mem::take(&mut run), at });
        }
        at = InsertPoint::After(row.key);
        let previous_height = if scale == next_scale { height } else { scale.rescale(height, next_scale) };
        let new_order = (previous_order != order).then_some(order);
        if previous_height != spec.height_px() || new_order.is_some() {
            updates.push(RowOp::Update {
                key: row.key,
                height_px: spec.height_px(),
                order: new_order,
                location: row.location,
                by_user: false,
            });
        }
    }
    if !run.is_empty() {
        ops.push(RowOp::Insert { rows: run, at });
    }
    ops.extend(updates);
    removed
}

fn incremental(
    geometry: &RowGeometry,
    changes: RowChanges,
    arrivals: bool,
    ops: &mut Vec<RowOp>,
) -> Option<Vec<RowKey>> {
    let RowChanges { count, removed, mut inserted, updated } = changes;
    let retained = geometry.count().checked_sub(removed.len())?;
    if geometry.is_empty() || count != retained.checked_add(inserted.len())? || (retained == 0 && count != 0) {
        return None;
    }
    let mut deleted = Vec::with_capacity(removed.len());
    for &key in &removed {
        deleted.push(geometry.index(key)?);
    }
    deleted.sort_unstable();
    if deleted.windows(2).any(|pair| pair[0] == pair[1]) {
        return None;
    }
    if !removed.is_empty() {
        ops.push(RowOp::Delete(removed.clone()));
    }
    inserted.sort_unstable_by_key(|&(position, _)| position);
    let mut seen = HashSet::with_capacity_and_hasher(inserted.len(), Quick::default());
    let mut cursor = 0;
    let mut skipped = 0;
    while cursor < inserted.len() {
        let start = inserted[cursor].0;
        let before = start.checked_sub(cursor)?;
        if start >= count || (cursor > 0 && start <= inserted[cursor - 1].0) {
            return None;
        }
        let (at, mut order) = if before == 0 {
            (InsertPoint::Start, INITIAL_ORDER)
        } else {
            while skipped < deleted.len() && deleted[skipped] < before + skipped {
                skipped += 1;
            }
            let key = geometry.key_at_index(before + skipped - 1)?;
            (InsertPoint::After(key), geometry.order(key)?)
        };
        let arrival = arrivals && before == retained;
        let mut run = Vec::new();
        while let Some(&(position, row)) = inserted.get(cursor) {
            if position != start + run.len() {
                break;
            }
            if position >= count || geometry.contains(row.key) || !seen.insert(row.key) {
                return None;
            }
            run.push(row.spec(&mut order, arrival));
            cursor += 1;
        }
        ops.push(RowOp::Insert { rows: run, at });
    }
    let mut heights = HashMap::with_hasher(Quick::default());
    let repeated = updated.len() > 1;
    for (key, height, location) in updated {
        if !deleted.is_empty() && deleted.binary_search(&geometry.index(key)?).is_ok() {
            return None;
        }
        let height_px = RowSpec::storable_height(height);
        let previous = if repeated { heights.insert(key, height_px) } else { None };
        if previous.or_else(|| geometry.height_px(key))? != height_px {
            ops.push(RowOp::Update { key, height_px, order: None, location, by_user: false });
        }
    }
    Some(removed)
}
