use std::ops::Range;

use telegram_chat_position::*;

use super::scenario::reference_index;
use super::world::{World, WorldRow};

pub struct HistoryServer {
    pub history: Vec<WorldRow>,
    pub loaded: Range<usize>,
    pub scale: PixelScale,
    pages: Vec<(PageDirection, isize)>,
    windows: Vec<(WindowTarget, IntentId, isize)>,
}

impl HistoryServer {
    const PAGE_SIZE: usize = 50;
    const WINDOW_RADIUS: usize = 40;
    const NEWEST_WINDOW: usize = 80;
    const PAGE_ANSWER_FRAMES: isize = 3;
    const PRELOAD_ANSWER_FRAMES: isize = 12;

    pub fn new(world: &World) -> Self {
        Self {
            history: world.history.clone(),
            loaded: world.loaded.clone(),
            scale: world.scale(),
            pages: Vec::new(),
            windows: Vec::new(),
        }
    }

    pub fn outstanding_pages(&self) -> Vec<PageDirection> {
        self.pages.iter().map(|p| p.0).collect()
    }

    pub fn outstanding_windows(&self) -> Vec<IntentId> {
        self.windows.iter().map(|w| w.1).collect()
    }

    pub fn window_edges(&self) -> WindowEdges {
        WindowEdges::new(self.loaded.start == 0, self.loaded.end == self.history.len())
    }

    pub fn index_of(&self, key: RowKey) -> Option<usize> {
        self.history.iter().position(|r| r.key == key.0)
    }

    pub fn handle(&mut self, request: AdapterRequest, frame: isize) {
        match request {
            AdapterRequest::LoadPage(direction) => {
                if !self.pages.iter().any(|p| p.0 == direction) {
                    self.pages.push((direction, frame + Self::PAGE_ANSWER_FRAMES));
                }
            }
            AdapterRequest::LoadWindow { target, for_intent } => {
                self.windows.retain(|w| w.1 != for_intent);
                self.windows.push((target, for_intent, frame + Self::PRELOAD_ANSWER_FRAMES));
            }
            AdapterRequest::CancelWindow(id) => self.windows.retain(|w| w.1 != id),
            AdapterRequest::Progress { .. } | AdapterRequest::Toast(_) | AdapterRequest::Flight { .. } => {}
        }
    }

    pub fn set_loaded(&mut self, range: Range<usize>) -> Vec<RowSpec> {
        let lower = range.start.min(self.history.len());
        let upper = range.end.max(lower).min(self.history.len());
        self.loaded = lower..upper;
        let s = self.scale;
        self.loaded.clone().map(|i| self.history[i].spec(s, false)).collect()
    }

    pub fn record(&mut self, ops: &[RowOp]) {
        let scale = self.scale;
        let to_row = |spec: RowSpec| WorldRow::new(spec.key.0, scale.points(spec.height_px()), spec.flags, spec.order);
        for op in ops {
            match op {
                RowOp::Insert { rows, at } => {
                    let idx = reference_index(*at, self.loaded.clone(), |k| self.index_of(k));
                    let wrs: Vec<WorldRow> = rows.iter().copied().map(to_row).collect();
                    self.insert_rows(wrs, idx);
                }
                RowOp::Delete(keys) => {
                    for &key in keys {
                        if let Some(i) = self.index_of(key) {
                            self.remove_at(i);
                        }
                    }
                }
                RowOp::Update { key, height_px, .. } => {
                    if let Some(i) = self.index_of(*key) {
                        self.history[i].height_pt = scale.points(RowSpec::storable_height(*height_px));
                    }
                }
                RowOp::Rename { key, to } => {
                    if let Some(i) = self.index_of(*key) {
                        if self.index_of(*to).is_none() {
                            self.history[i].key = to.0;
                        }
                    }
                }
                RowOp::Regroup { members, into, .. } => {
                    let mut indices: Vec<usize> = members.iter().filter_map(|&k| self.index_of(k)).collect();
                    indices.sort_unstable();
                    let Some(&first) = indices.first() else { continue };
                    for &i in indices.iter().rev() {
                        self.remove_at(i);
                    }
                    self.insert_rows(vec![to_row(*into)], first);
                }
                RowOp::SetFlags(key, flags) => {
                    if let Some(i) = self.index_of(*key) {
                        self.history[i].flags = *flags;
                    }
                }
                RowOp::Move { key, to, order } => {
                    let Some(i) = self.index_of(*key) else { continue };
                    let mut moved = self.history[i].clone();
                    self.remove_at(i);
                    if let Some(ord) = order {
                        moved.order = *ord;
                    }
                    let idx = reference_index(*to, self.loaded.clone(), |k| self.index_of(k));
                    self.insert_rows(vec![moved], idx);
                }
                RowOp::ReplaceWindow(_) => {}
            }
        }
    }

    fn insert_rows(&mut self, rows: Vec<WorldRow>, index: usize) {
        let count = rows.len();
        let at = index.min(self.history.len());
        self.history.splice(at..at, rows);
        if at < self.loaded.start {
            self.loaded = (self.loaded.start + count)..(self.loaded.end + count);
        } else if at <= self.loaded.end {
            self.loaded = self.loaded.start..(self.loaded.end + count);
        }
    }

    fn remove_at(&mut self, index: usize) {
        self.history.remove(index);
        if index < self.loaded.start {
            self.loaded = (self.loaded.start - 1)..(self.loaded.end - 1);
        } else if index < self.loaded.end {
            self.loaded = self.loaded.start..(self.loaded.end - 1);
        }
    }

    pub fn deliver_due(&mut self, frame: isize) -> Vec<PositionTransaction> {
        let mut out = Vec::new();
        let due_pages: Vec<(PageDirection, isize)> = self.pages.iter().copied().filter(|p| p.1 <= frame).collect();
        self.pages.retain(|p| p.1 > frame);
        for (dir, _) in due_pages {
            let older = dir == PageDirection::Older;
            let added = if older {
                self.loaded.start.saturating_sub(Self::PAGE_SIZE)..self.loaded.start
            } else {
                self.loaded.end..(self.loaded.end + Self::PAGE_SIZE).min(self.history.len())
            };
            let s = self.scale;
            let specs: Vec<RowSpec> = added.clone().map(|i| self.history[i].spec(s, false)).collect();
            self.loaded = if older { added.start..self.loaded.end } else { self.loaded.start..added.end };
            let ops = if specs.is_empty() {
                Vec::new()
            } else {
                vec![RowOp::Insert { rows: specs, at: if older { InsertPoint::Start } else { InsertPoint::End } }]
            };
            out.push(PositionTransaction {
                ops,
                window: Some(self.window_edges()),
                cause: if older { TransactionCause::PageOlder } else { TransactionCause::PageNewer },
                ..PositionTransaction::new()
            });
        }
        let due_windows: Vec<(WindowTarget, IntentId, isize)> = self.windows.iter().copied().filter(|w| w.2 <= frame).collect();
        self.windows.retain(|w| w.2 > frame);
        for (target, id, _) in due_windows {
            let (range, key): (Range<usize>, Option<RowKey>) = match target {
                WindowTarget::Around(hr) => {
                    let index = hr.0 as usize;
                    if index >= self.history.len() {
                        out.push(PositionTransaction { resolutions: vec![TargetResolution::Missing(id)], ..PositionTransaction::new() });
                        continue;
                    }
                    (index.saturating_sub(Self::WINDOW_RADIUS)..(index + Self::WINDOW_RADIUS + 1), Some(RowKey(self.history[index].key)))
                }
                WindowTarget::Newest => (
                    self.history.len().saturating_sub(Self::NEWEST_WINDOW)..self.history.len(),
                    self.history.last().map(|r| RowKey(r.key)),
                ),
                WindowTarget::Oldest => (0..Self::NEWEST_WINDOW, self.history.first().map(|r| RowKey(r.key))),
            };
            let specs = self.set_loaded(range);
            let resolution = key.map_or(TargetResolution::Missing(id), |k| TargetResolution::Found(id, k, None));
            out.push(PositionTransaction {
                ops: vec![RowOp::ReplaceWindow(specs)],
                window: Some(self.window_edges()),
                resolutions: vec![resolution],
                cause: TransactionCause::History,
                ..PositionTransaction::new()
            });
        }
        out
    }

    pub fn incoming(&mut self, key: i64, height_pt: f64) -> Option<PositionTransaction> {
        let holds_newest = self.loaded.end == self.history.len();
        let order = HistoryOrder::new(self.history.last().map_or(1_700_000_000, |r| r.order.major) + 60, 0);
        self.history.push(WorldRow::new(key, height_pt, RowFlags::EMPTY, order));
        if !holds_newest {
            return None;
        }
        self.loaded = self.loaded.start..self.history.len();
        let spec = self.history[self.history.len() - 1].spec(self.scale, true);
        Some(PositionTransaction {
            ops: vec![RowOp::Insert { rows: vec![spec], at: InsertPoint::End }],
            window: Some(self.window_edges()),
            cause: TransactionCause::History,
            ..PositionTransaction::new()
        })
    }
}
