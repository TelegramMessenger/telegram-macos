use std::collections::{HashMap, HashSet};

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
    let mut keys = HashSet::with_capacity(rows.len());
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

#[derive(Default)]
pub struct RowPlanner {
    revised_orders: HashMap<RowKey, HistoryOrder>,
}

impl RowPlanner {
    pub fn plan(
        &mut self,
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
        match rows {
            RowWindow::Full(rows) => self.full(engine.geometry(), scale, next_scale, rows, arrivals, &mut tx.ops),
            RowWindow::Changes(changes) if scale == next_scale => {
                self.incremental(engine.geometry(), changes, arrivals, &mut tx.ops)
            }
            RowWindow::Changes(_) => None,
        }
    }

    fn full(
        &mut self,
        geometry: &RowGeometry,
        scale: PixelScale,
        next_scale: PixelScale,
        mut rows: Vec<WindowRow>,
        arrivals: bool,
        ops: &mut Vec<RowOp>,
    ) -> Option<Vec<RowKey>> {
        let Difference { removed, last_common, reordered } = difference(geometry, &mut rows);
        self.revised_orders.clear();
        let mut order = INITIAL_ORDER;
        if !rows.is_empty() && (last_common.is_none() || reordered) {
            ops.push(RowOp::ReplaceWindow(rows.into_iter().map(|row| row.spec(&mut order, false)).collect()));
            return Some(removed);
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
            if previous_order != order {
                self.revised_orders.insert(row.key, order);
            }
            let previous_height = if scale == next_scale { height } else { scale.rescale(height, next_scale) };
            if previous_height != spec.height_px() {
                updates.push(RowOp::Update {
                    key: row.key,
                    height_px: spec.height_px(),
                    location: row.location,
                    by_user: false,
                });
            }
        }
        if !run.is_empty() {
            ops.push(RowOp::Insert { rows: run, at });
        }
        ops.extend(updates);
        Some(removed)
    }

    fn incremental(
        &mut self,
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
        let mut seen = HashSet::with_capacity(inserted.len());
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
                let previous = self.revised_orders.get(&key).copied().or_else(|| geometry.order(key))?;
                (InsertPoint::After(key), previous)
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
        let mut heights = HashMap::new();
        let repeated = updated.len() > 1;
        for (key, height, location) in updated {
            if !deleted.is_empty() && deleted.binary_search(&geometry.index(key)?).is_ok() {
                return None;
            }
            let height_px = RowSpec::storable_height(height);
            let previous = if repeated { heights.insert(key, height_px) } else { None };
            if previous.or_else(|| geometry.height_px(key))? != height_px {
                ops.push(RowOp::Update { key, height_px, location, by_user: false });
            }
        }
        for key in &removed {
            self.revised_orders.remove(key);
        }
        Some(removed)
    }
}
