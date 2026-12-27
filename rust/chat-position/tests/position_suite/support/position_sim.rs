use std::collections::{BTreeSet, HashMap, HashSet};
use std::ops::RangeInclusive;

use telegram_chat_position::*;

use super::curves::{self, VirtualClock};
use super::frame_sample::{AnchorSample, ChangeRecord, DepartingSample, FrameSample, RenameRecord, RowSample, SamplePhase, TransactionRecord};
use super::scenario::{reference_index, SimInput};
use super::sim_geometry::{SimGeometry, SimGeometrySnapshot};
use super::sim_residuals::{ContentResidualKind, RowResidualAmounts, SimContentMotion, SimResidual, SimRowMotion};
use super::sim_rows::{InnerMorph, LocationInverse};
use super::world::World;

pub struct Ghost {
    pub key: RowKey,
    pub layer: i64,
    pub begin: f64,
    pub start_opacity: f64,
}

pub struct PositionSim {
    pub clock: VirtualClock,
    pub lines: Lines,
    pub frame: isize,
    pub is_visible: bool,
    pub last_far_start: bool,
    pub last_record: TransactionRecord,
    pub mode: ModeSummary,
    pub window: WindowEdges,
    pub geometry: SimGeometry,
    pub model_offset_px: Px,
    pub slack_px: Px,
    pub content: SimContentMotion,
    pub row_motions: HashMap<RowKey, SimRowMotion>,
    pub morphs: HashMap<RowKey, InnerMorph>,
    pub appearing: HashMap<RowKey, f64>,
    pub ghosts: Vec<Ghost>,
    pub layers: HashMap<RowKey, i64>,
    pub navigation: Option<(IntentId, f64)>,
    pub trail: Option<(f64, f64, f64)>,
    pending_wheel_px: Vec<Px>,
    input_active_until: Option<f64>,
    next_layer: i64,
    lines_before_ops: Lines,
    presented_before_ops: HashMap<RowKey, (f64, f64, f64)>,
    geometry_before_ops: Option<SimGeometrySnapshot>,
    renamed_origins: HashMap<RowKey, RowKey>,
    merged_spans: HashMap<RowKey, (Px, Px)>,
    merged_ranges: HashMap<RowKey, RangeInclusive<usize>>,
    drawn_before_ops: HashSet<RowKey>,
    motions_before_ops: HashMap<RowKey, SimRowMotion>,
    morphed_keys: HashSet<RowKey>,
}

impl PositionSim {
    const LAZY_MARGIN_VIEWPORTS: f64 = 0.125;
    const GHOST_FADE: f64 = 0.2;
    const APPEAR_FADE: f64 = 0.2;
    const COMPENSATION_CURVE: MotionCurve = MotionCurve::EaseOut { duration: 0.2 };
    const RESUME_CURVE_MINIMUM: f64 = 0.15;
    const WHEEL_SETTLE: f64 = 0.1;

    pub fn new(world: &World, clock: VirtualClock) -> Self {
        let lines = world.lines();
        Self {
            clock,
            lines,
            frame: 0,
            is_visible: true,
            last_far_start: false,
            last_record: TransactionRecord::new(0, true, 0.2),
            mode: ModeSummary::EMPTY,
            window: WindowEdges::WHOLE,
            geometry: SimGeometry::new(),
            model_offset_px: 0,
            slack_px: 0,
            content: SimContentMotion::default(),
            row_motions: HashMap::new(),
            morphs: HashMap::new(),
            appearing: HashMap::new(),
            ghosts: Vec::new(),
            layers: HashMap::new(),
            navigation: None,
            trail: None,
            pending_wheel_px: Vec::new(),
            input_active_until: None,
            next_layer: 1,
            lines_before_ops: lines,
            presented_before_ops: HashMap::new(),
            geometry_before_ops: None,
            renamed_origins: HashMap::new(),
            merged_spans: HashMap::new(),
            merged_ranges: HashMap::new(),
            drawn_before_ops: HashSet::new(),
            motions_before_ops: HashMap::new(),
            morphed_keys: HashSet::new(),
        }
    }

    pub fn now(&self) -> f64 {
        self.clock.now.seconds
    }

    pub fn row_count(&self) -> usize {
        self.geometry.count()
    }

    pub fn keys(&self) -> Vec<RowKey> {
        self.geometry.keys()
    }

    pub fn is_navigating(&self) -> bool {
        self.navigation.is_some()
    }

    pub fn presented_offset_px(&self) -> f64 {
        (self.model_offset_px as f64) + self.content.amount(self.now())
    }

    pub fn is_input_active(&self) -> bool {
        self.input_active_until.is_some_and(|u| self.now() < u) || !self.pending_wheel_px.is_empty()
    }

    pub fn running_motions(&self) -> usize {
        self.content.residuals.len()
            + self.row_motions.values().filter(|m| !m.is_empty()).count()
            + self.morphs.len()
            + self.ghosts.len()
            + self.appearing.len()
    }

    pub fn scroll_range(&mut self) -> RangeInclusive<Px> {
        let newest = self.geometry.total_px() + self.slack_px - self.lines.pin_line_px();
        (-self.lines.top_px).min(newest)..=newest
    }

    pub fn pin_offset(&mut self, pin: PinTarget) -> Px {
        let newest = *self.scroll_range().end();
        let Some(index) = self.geometry.last_pin_target_index() else { return newest };
        let bottom = self.geometry.bottom_px_idx(index);
        if index < self.geometry.count() - 1 && bottom < self.lines.readable_px() {
            newest
        } else {
            (bottom - self.lines.pin_line_px() + pin.revealed_trailing_px).min(newest)
        }
    }

    pub fn clamp_to_range(&mut self, offset: Px) -> Px {
        let range = self.scroll_range();
        offset.max(*range.start()).min(*range.end())
    }

    pub fn presented_content_span(&mut self, key: RowKey) -> Option<(f64, f64)> {
        let index = self.geometry.index_of(key)?;
        let amounts = self.row_motions.get(&key).map_or(RowResidualAmounts::default(), |m| m.amounts(self.now()));
        let top = (self.geometry.top_px_idx(index) as f64) + amounts.top;
        Some((top, top + (self.geometry.row(index).height_px() as f64) + amounts.height))
    }

    pub fn presented_screen_y(&mut self, key: RowKey, point: f64) -> Option<f64> {
        let span = self.presented_content_span(key)?;
        let pt = self.morphs.get(&key).map_or(point, |m| m.presented_point(point, self.now()));
        Some(span.0 + pt - self.presented_offset_px())
    }

    pub fn snapshot(&mut self, time: PositionTime) -> Snapshot {
        let pres = self.presented_offset_px().round() as Px;
        let top = self.presented_top();
        Snapshot::new(time, self.model_offset_px, pres, top, self.is_visible)
    }

    pub fn presented_top(&mut self) -> Option<PresentedPoint> {
        if self.geometry.count() == 0 {
            return None;
        }
        let presented = self.presented_offset_px();
        let line = self.lines.top_px as f64;
        let epsilon = self.lines.epsilon_px() as f64;
        let start = self.geometry.index_containing((presented + line).floor() as Px).unwrap_or_else(|| {
            if presented + line < 0.0 { 0 } else { self.geometry.count() - 1 }
        });
        let lo = start.saturating_sub(3);
        let hi = (start + 3).min(self.geometry.count() - 1);
        for index in lo..=hi {
            let row = self.geometry.row(index);
            if row.height_px() <= 0 || !row.flags.is_disjoint(RowFlags::READING_EXCLUDED) {
                continue;
            }
            let Some(top) = self.presented_screen_y(row.key, 0.0) else { continue };
            let Some(bottom) = self.presented_screen_y(row.key, row.height_px() as f64) else { continue };
            if !(bottom > line + epsilon) {
                continue;
            }
            return Some(if top >= line {
                PresentedPoint::new(row.key, 0, top.round() as Px)
            } else {
                PresentedPoint::new(row.key, (line - top).round() as Px, self.lines.top_px)
            });
        }
        None
    }

    pub fn apply(&mut self, decision: &Decision, transaction: Option<&PositionTransaction>, record_frame: isize) {
        let t = self.now();
        let mut record = TransactionRecord::new(record_frame, false, 0.0);
        let mut far_start = false;
        self.lines_before_ops = self.lines;
        if let Some(new_lines) = transaction.and_then(|tx| tx.lines) {
            if new_lines.scale != self.lines.scale {
                self.rescale(new_lines.scale);
                self.lines_before_ops = new_lines;
            }
            self.lines = new_lines;
        }
        if let Some(edges) = transaction.and_then(|tx| tx.window) {
            self.window = edges;
        }
        self.slack_px = decision.bottom_slack_px;
        self.mode = decision.mode;
        let animated = if self.is_visible {
            match decision.motion {
                Motion::Animated(c) => Some(c),
                Motion::Instant => None,
            }
        } else {
            None
        };
        record.animated = animated.is_some();
        record.motion_duration = animated.map_or(0.0, |c| c.duration());
        let ops: &[RowOp] = transaction.map_or(&[], |tx| tx.ops.as_slice());
        let retargets_navigation = matches!(decision.navigation, NavigationCommand::Retarget(_));
        let resume_after_ops = !retargets_navigation && !ops.is_empty() && self.navigation.is_some();
        if (retargets_navigation || resume_after_ops) && (self.content.has_navigation() || !self.content.is_empty()) {
            self.freeze_presentation(t);
        }
        let old_offset = self.model_offset_px;
        let presented_before = self.presented_offset_px();
        let mut old: HashMap<RowKey, (Px, Px)> = HashMap::new();
        self.presented_before_ops.clear();
        self.renamed_origins.clear();
        self.merged_spans.clear();
        self.merged_ranges.clear();
        self.morphed_keys.clear();
        let snap_opt = if !ops.is_empty() && (animated.is_some() || !self.row_motions.is_empty()) {
            Some(self.geometry.snapshot())
        } else {
            None
        };
        self.geometry_before_ops = snap_opt.clone();
        self.drawn_before_ops = if self.geometry_before_ops.is_none() { HashSet::new() } else { self.layers.keys().copied().collect() };
        self.motions_before_ops = if self.geometry_before_ops.is_none() { HashMap::new() } else { self.row_motions.clone() };
        let layer_keys: Vec<RowKey> = self.layers.keys().copied().collect();
        for key in layer_keys {
            let Some(index) = self.geometry.index_of(key) else { continue };
            let top = self.geometry.top_px_idx(index);
            let h = self.geometry.row(index).height_px();
            old.insert(key, (top, h));
            if !ops.is_empty() {
                if let Some(span) = self.presented_content_span(key) {
                    self.presented_before_ops.insert(key, (span.0, span.1, self.opacity(key)));
                }
            }
        }
        if animated.is_some() && !ops.is_empty() {
            let viewport = self.lines.viewport_px as f64;
            let lo = (self.model_offset_px as f64).min(presented_before) - viewport;
            let hi = (self.model_offset_px as f64).max(presented_before) + 2.0 * viewport;
            for index in self.geometry.indices_overlapping(lo, hi) {
                let row = self.geometry.row(index);
                if !old.contains_key(&row.key) {
                    old.insert(row.key, (self.geometry.top_px_idx(index), row.height_px()));
                }
            }
            let rm_keys: Vec<RowKey> = self.row_motions.keys().copied().collect();
            for key in rm_keys {
                if !old.contains_key(&key) {
                    if let Some(index) = self.geometry.index_of(key) {
                        old.insert(key, (self.geometry.top_px_idx(index), self.geometry.row(index).height_px()));
                    }
                }
            }
        }
        let mut inserted = Vec::new();
        for op in ops {
            self.apply_op(op, animated, &mut old, &mut inserted, &mut record);
        }
        self.presented_before_ops.clear();
        let starting = matches!(decision.navigation, NavigationCommand::Start(_));
        match decision.anchor {
            DecisionAnchor::Point(anchor) => {
                let target = self
                    .geometry
                    .top_px_of(anchor.key)
                    .map_or(decision.offset_px, |top| top + anchor.point_px - anchor.screen_y_px);
                self.model_offset_px = self.clamp_to_range(target);
            }
            DecisionAnchor::Edge(pin) => {
                let po = self.pin_offset(pin);
                self.model_offset_px = self.clamp_to_range(po);
            }
            DecisionAnchor::None => {
                self.model_offset_px = self.clamp_to_range(if starting { old_offset } else { decision.offset_px });
            }
        }
        let edge = matches!(decision.anchor, DecisionAnchor::Edge(_));
        let animates_on_edge = edge && !old.is_empty();
        if let Some(curve) = animated {
            self.restart_morphs(t, curve);
        }
        if let Some(snapshot) = snap_opt {
            let inserted_set: HashSet<RowKey> = inserted.iter().copied().collect();
            let pres_after = if animated.is_some() && animates_on_edge { presented_before } else { self.presented_offset_px() };
            self.admit_entering_rows(&mut old, &snapshot, &inserted_set, pres_after, animated.is_none());
        }
        if let Some(curve) = animated {
            self.add_residuals(&old, old_offset, animates_on_edge, curve, t);
        }
        self.geometry_before_ops = None;
        self.drawn_before_ops.clear();
        self.motions_before_ops.clear();
        match decision.navigation {
            NavigationCommand::Start(start) => self.start_navigation(start, t, &mut far_start),
            NavigationCommand::Retarget(retarget) => self.resume(retarget.target_offset_px, retarget.minimum_remaining, t),
            NavigationCommand::Cancel(id) => {
                if self.navigation.is_some_and(|n| n.0 == id) {
                    self.navigation = None;
                    self.trail = None;
                }
            }
            NavigationCommand::None => {
                if resume_after_ops {
                    self.resume(decision.offset_px, Self::RESUME_CURVE_MINIMUM, t);
                }
            }
        }
        if animated.is_some() {
            let viewport = self.lines.viewport_px as f64;
            let presented_offset = self.presented_offset_px();
            for key in inserted {
                if let Some(span) = self.presented_content_span(key) {
                    if span.0 - presented_offset < viewport && span.1 - presented_offset > 0.0 {
                        self.appearing.insert(key, t);
                    }
                }
            }
        }
        for &kind in &decision.cancelled_timers {
            self.clock.cancel(kind);
        }
        for &request in &decision.timers {
            self.clock.schedule(request);
        }
        self.realise();
        self.last_record = record;
        self.last_far_start = far_start;
    }

    fn apply_op(
        &mut self,
        op: &RowOp,
        animated: Option<MotionCurve>,
        old: &mut HashMap<RowKey, (Px, Px)>,
        inserted: &mut Vec<RowKey>,
        record: &mut TransactionRecord,
    ) {
        let scale = self.lines.scale;
        match op {
            RowOp::Insert { rows: specs, at } => {
                let count = self.geometry.count();
                let idx = reference_index(*at, 0..count, |k| self.geometry.index_of(k));
                self.geometry.insert(specs, idx);
                for spec in specs {
                    inserted.push(spec.key);
                    record.inserted.push(spec.key.0);
                    record.changes.push(ChangeRecord { key: spec.key.0, delta_pt: scale.points(spec.height_px()), location: "insert".into() });
                }
            }
            RowOp::Delete(keys) => {
                for &key in keys {
                    self.delete(key, animated, old, record);
                }
            }
            RowOp::Update { key, height_px, location, .. } => {
                let Some(index) = self.geometry.index_of(*key) else { return };
                let mut row = self.geometry.row(index);
                let old_height = row.height_px();
                row.set_height_px(*height_px);
                self.geometry.set(row, index);
                self.morph(*key, old_height, row.height_px(), *location, animated);
                record.changes.push(ChangeRecord {
                    key: key.0,
                    delta_pt: scale.points(row.height_px() - old_height),
                    location: format!("{location:?}"),
                });
            }
            RowOp::Rename { key, to } => {
                let Some(index) = self.geometry.index_of(*key) else { return };
                if self.geometry.contains(*to) {
                    return;
                }
                let mut row = self.geometry.row(index);
                row.key = *to;
                self.geometry.set(row, index);
                self.transfer(*key, *to, old);
                let origin = self.renamed_origins.remove(key).unwrap_or(*key);
                self.renamed_origins.insert(*to, origin);
                record.renamed.push(RenameRecord { from: key.0, to: to.0 });
            }
            RowOp::Regroup { members, into, location } => {
                let mut indices: Vec<usize> = members.iter().filter_map(|&k| self.geometry.index_of(k)).collect();
                indices.sort_unstable();
                let Some(&first) = indices.first() else { return };
                let ordered: Vec<RowKey> = indices.iter().map(|&i| self.geometry.row(i).key).collect();
                let spans: Vec<(Px, Px)> = ordered
                    .iter()
                    .filter_map(|&k| {
                        self.merged_spans
                            .get(&k)
                            .copied()
                            .or_else(|| self.geometry_before_ops.as_ref().and_then(|g| g.frame_of(*self.renamed_origins.get(&k).unwrap_or(&k))))
                    })
                    .collect();
                let origins: Vec<RangeInclusive<usize>> = ordered
                    .iter()
                    .filter_map(|&k| {
                        self.merged_ranges.get(&k).cloned().or_else(|| {
                            self.geometry_before_ops
                                .as_ref()
                                .and_then(|g| g.positions.get(self.renamed_origins.get(&k).unwrap_or(&k)).map(|&i| i..=i))
                        })
                    })
                    .collect();
                let old_height: Px = indices.iter().map(|&i| self.geometry.row(i).height_px()).sum();
                let mut candidates = Vec::with_capacity(ordered.len() + 1);
                if ordered.contains(&into.key) {
                    candidates.push(into.key);
                }
                candidates.extend_from_slice(&ordered);
                let source = candidates.into_iter().find(|k| self.layers.contains_key(k));
                for &index in indices.iter().rev() {
                    self.geometry.remove_at(index);
                }
                self.geometry.insert(&[*into], first);
                if let Some(src) = source {
                    if src != into.key {
                        self.transfer(src, into.key, old);
                    }
                }
                for &member in &ordered {
                    if member != into.key {
                        self.layers.remove(&member);
                        self.row_motions.remove(&member);
                        self.morphs.remove(&member);
                        self.appearing.remove(&member);
                        old.remove(&member);
                        record.renamed.push(RenameRecord { from: member.0, to: into.key.0 });
                    }
                }
                self.renamed_origins.remove(&into.key);
                if let (Some(low), Some(high)) = (origins.iter().map(|r| *r.start()).min(), origins.iter().map(|r| *r.end()).max()) {
                    self.merged_ranges.insert(into.key, low..=high);
                }
                if let (Some(top), Some(bottom)) = (spans.iter().map(|s| s.0).min(), spans.iter().map(|s| s.0 + s.1).max()) {
                    self.merged_spans.insert(into.key, (top, bottom - top));
                    if source.is_some() {
                        old.insert(into.key, (top, bottom - top));
                    }
                }
                if let (Some(curve), true) = (animated, self.layers.contains_key(&into.key)) {
                    let mut m = InnerMorph::default();
                    m.add(LocationInverse { location: *location, old_height_px: old_height, new_height_px: into.height_px() }, self.now(), curve);
                    self.morphs.insert(into.key, m);
                } else {
                    self.morphs.remove(&into.key);
                }
                self.morphed_keys.insert(into.key);
                record.changes.push(ChangeRecord {
                    key: into.key.0,
                    delta_pt: scale.points(into.height_px() - old_height),
                    location: "regroup".into(),
                });
            }
            RowOp::ReplaceWindow(specs) => {
                let kept: HashSet<RowKey> = specs.iter().map(|s| s.key).collect();
                for key in self.geometry.keys() {
                    if !kept.contains(&key) {
                        self.delete(key, animated, old, record);
                    }
                }
                let present: HashSet<RowKey> = self.geometry.keys().into_iter().collect();
                let mut resized = Vec::new();
                for spec in specs {
                    if let Some(prev) = self.geometry.row_of(spec.key) {
                        if prev.height_px() != spec.height_px() {
                            resized.push((spec.key, prev.height_px(), spec.height_px()));
                        }
                    }
                }
                self.geometry.replace_all(specs.clone());
                for (k, from, to) in resized {
                    self.morph(k, from, to, ChangeLocation::Whole, animated);
                    record.changes.push(ChangeRecord { key: k.0, delta_pt: scale.points(to - from), location: "whole".into() });
                }
                for spec in specs {
                    if !present.contains(&spec.key) {
                        inserted.push(spec.key);
                        record.inserted.push(spec.key.0);
                    }
                }
            }
            RowOp::SetFlags(key, flags) => {
                if let Some(index) = self.geometry.index_of(*key) {
                    let mut row = self.geometry.row(index);
                    row.flags = *flags;
                    self.geometry.set(row, index);
                }
            }
            RowOp::Move { key, to, order } => {
                let Some(index) = self.geometry.index_of(*key) else { return };
                let mut row = self.geometry.remove_at(index);
                if let Some(ord) = order {
                    row.order = *ord;
                }
                let count = self.geometry.count();
                let idx = reference_index(*to, 0..count, |k| self.geometry.index_of(k));
                self.geometry.insert(&[row], idx);
                record.changes.push(ChangeRecord { key: key.0, delta_pt: scale.points(row.height_px()), location: "move".into() });
            }
        }
    }

    fn morph(&mut self, key: RowKey, old_height: Px, new_height: Px, location: ChangeLocation, animated: Option<MotionCurve>) {
        self.morphed_keys.insert(key);
        let (Some(curve), true) = (animated, self.layers.contains_key(&key)) else {
            self.morphs.remove(&key);
            return;
        };
        let t = self.now();
        let entry = self.morphs.entry(key).or_default();
        entry.add(LocationInverse { location, old_height_px: old_height, new_height_px: new_height }, t, curve);
    }

    fn block_motion(&self, key: RowKey, snapshot: &SimGeometrySnapshot, touching_only: bool) -> Option<SimRowMotion> {
        let range = self.merged_ranges.get(&key).cloned().or_else(|| {
            let orig = self.renamed_origins.get(&key).copied().unwrap_or(key);
            snapshot.positions.get(&orig).map(|&i| i..=i)
        })?;
        let t = self.now();
        let old_top = snapshot.tops[*range.start()] as f64;
        let old_bottom = (snapshot.tops[*range.end()] + snapshot.rows[*range.end()].height_px()) as f64;
        let previous = (*range.start() as isize) - 1;
        let next = *range.end() + 1;
        let previous_drawn = previous >= 0 && self.drawn_before_ops.contains(&snapshot.rows[previous as usize].key);
        let next_drawn = next < snapshot.rows.len() && self.drawn_before_ops.contains(&snapshot.rows[next].key);
        if previous_drawn {
            let pu = previous as usize;
            let motion = self.motions_before_ops.get(&snapshot.rows[pu].key);
            let amounts = motion.map_or(RowResidualAmounts::default(), |m| m.amounts(t));
            if (((snapshot.tops[pu] + snapshot.rows[pu].height_px()) as f64) + amounts.top + amounts.height - old_top).abs() <= 1.0 {
                return motion.map(|m| m.following_edge(true));
            }
        }
        if next_drawn {
            let motion = self.motions_before_ops.get(&snapshot.rows[next].key);
            let top_res = motion.map_or(0.0, |m| m.amounts(t).top);
            if ((snapshot.tops[next] as f64) + top_res - old_bottom).abs() <= 1.0 {
                return motion.map(|m| m.following_edge(false));
            }
        }
        if touching_only {
            if previous_drawn && !next_drawn {
                return self.motions_before_ops.get(&snapshot.rows[previous as usize].key).map(|m| m.following_edge(true));
            }
            if next_drawn && !previous_drawn {
                return self.motions_before_ops.get(&snapshot.rows[next].key).map(|m| m.following_edge(false));
            }
            return None;
        }
        let mut below = next;
        let mut above = previous;
        while below < snapshot.rows.len() || above >= 0 {
            if below < snapshot.rows.len() && self.drawn_before_ops.contains(&snapshot.rows[below].key) {
                return self.motions_before_ops.get(&snapshot.rows[below].key).map(|m| m.following_edge(false));
            }
            if above >= 0 && self.drawn_before_ops.contains(&snapshot.rows[above as usize].key) {
                return self.motions_before_ops.get(&snapshot.rows[above as usize].key).map(|m| m.following_edge(true));
            }
            below += 1;
            above -= 1;
        }
        None
    }

    fn restart_morphs(&mut self, t: f64, curve: MotionCurve) {
        let keys: Vec<RowKey> = self.morphs.keys().copied().collect();
        for key in keys {
            if self.morphed_keys.contains(&key) {
                continue;
            }
            let finished = self.morphs.get(&key).map_or(true, |m| m.is_finished(t));
            if finished {
                continue;
            }
            if let Some(row) = self.geometry.row_of(key) {
                if let Some(m) = self.morphs.get_mut(&key) {
                    m.add(LocationInverse::identity(row.height_px()), t, curve);
                }
            }
        }
    }

    fn viewport_windows(&self, presented: f64, include_trail: bool) -> Vec<(f64, f64)> {
        let viewport = self.lines.viewport_px as f64;
        let margin = (viewport * Self::LAZY_MARGIN_VIEWPORTS).ceil();
        let mut windows = vec![((self.model_offset_px as f64) - margin, (self.model_offset_px as f64) + viewport + margin)];
        if presented != self.model_offset_px as f64 {
            windows.push((presented - margin, presented + viewport + margin));
        }
        if include_trail {
            if let Some((low, high, until)) = self.trail {
                if until > self.now() {
                    windows.push((low - margin, high + viewport + margin));
                }
            }
        }
        windows
    }

    fn admit_entering_rows(
        &mut self,
        old: &mut HashMap<RowKey, (Px, Px)>,
        snapshot: &SimGeometrySnapshot,
        inserted: &HashSet<RowKey>,
        presented_after: f64,
        touching_only: bool,
    ) {
        let windows = self.viewport_windows(presented_after, false);
        for (low, high) in windows {
            for index in self.geometry.indices_overlapping(low, high) {
                let key = self.geometry.row(index).key;
                if self.layers.contains_key(&key) || old.contains_key(&key) || inserted.contains(&key) {
                    continue;
                }
                let frame = self
                    .merged_spans
                    .get(&key)
                    .copied()
                    .or_else(|| snapshot.frame_of(self.renamed_origins.get(&key).copied().unwrap_or(key)));
                let Some(frame) = frame else { continue };
                old.insert(key, frame);
                if let Some(motion) = self.block_motion(key, snapshot, touching_only) {
                    if !motion.is_empty() {
                        self.row_motions.insert(key, motion);
                    }
                }
            }
        }
    }

    fn delete(
        &mut self,
        key: RowKey,
        animated: Option<MotionCurve>,
        old: &mut HashMap<RowKey, (Px, Px)>,
        record: &mut TransactionRecord,
    ) {
        let Some(index) = self.geometry.index_of(key) else { return };
        let row = self.geometry.row(index);
        if animated.is_some() {
            if let (Some(&layer), Some(&(top, bottom, opacity))) = (self.layers.get(&key), self.presented_before_ops.get(&key)) {
                let pres = self.presented_offset_px();
                let vis = (bottom - pres).min(self.lines_before_ops.bottom_px as f64)
                    - (top - pres).max(self.lines_before_ops.top_px as f64);
                if vis > 0.0 {
                    self.ghosts.push(Ghost { key, layer, begin: self.now(), start_opacity: opacity });
                }
            }
        }
        self.geometry.remove_at(index);
        self.layers.remove(&key);
        self.row_motions.remove(&key);
        self.morphs.remove(&key);
        self.appearing.remove(&key);
        old.remove(&key);
        record.deleted.push(key.0);
        record.changes.push(ChangeRecord { key: key.0, delta_pt: -self.lines.scale.points(row.height_px()), location: "delete".into() });
    }

    fn transfer(&mut self, from: RowKey, to: RowKey, old: &mut HashMap<RowKey, (Px, Px)>) {
        if let Some(v) = self.layers.remove(&from) {
            self.layers.insert(to, v);
        } else {
            self.layers.remove(&to);
        }
        if let Some(v) = self.row_motions.remove(&from) {
            self.row_motions.insert(to, v);
        } else {
            self.row_motions.remove(&to);
        }
        if let Some(v) = self.morphs.remove(&from) {
            self.morphs.insert(to, v);
        } else {
            self.morphs.remove(&to);
        }
        if let Some(v) = self.appearing.remove(&from) {
            self.appearing.insert(to, v);
        } else {
            self.appearing.remove(&to);
        }
        if let Some(v) = old.remove(&from) {
            old.insert(to, v);
        } else {
            old.remove(&to);
        }
    }

    fn add_residuals(&mut self, old: &HashMap<RowKey, (Px, Px)>, old_offset: Px, edge: bool, curve: MotionCurve, t: f64) {
        let shift = (self.model_offset_px - old_offset) as f64;
        for (&key, &(before_top, before_height)) in old {
            let Some(index) = self.geometry.index_of(key) else { continue };
            let mut motion = self.row_motions.remove(&key).unwrap_or_default();
            let top_delta = ((before_top - self.geometry.top_px_idx(index)) as f64) + if edge { 0.0 } else { shift };
            let height_delta = (before_height - self.geometry.row(index).height_px()) as f64;
            motion.restart(top_delta, height_delta, t, curve);
            if !motion.is_empty() {
                self.row_motions.insert(key, motion);
            }
        }
        let existing_keys: Vec<RowKey> = self.row_motions.keys().copied().collect();
        for key in existing_keys {
            if !old.contains_key(&key) {
                if let Some(mut motion) = self.row_motions.remove(&key) {
                    motion.restart(0.0, 0.0, t, curve);
                    if !motion.is_empty() {
                        self.row_motions.insert(key, motion);
                    }
                }
            }
        }
        self.content.restart(if edge { (old_offset - self.model_offset_px) as f64 } else { 0.0 }, t, curve);
    }

    fn resume(&mut self, target: Px, minimum_remaining: f64, t: f64) {
        let Some((id, end)) = self.navigation else { return };
        let remaining = (end - t).max(minimum_remaining);
        let clamped = self.clamp_to_range(target);
        self.content.add(SimResidual {
            amount: (self.model_offset_px - clamped) as f64,
            begin: t,
            curve: MotionCurve::EaseOut { duration: remaining },
            kind: ContentResidualKind::Navigation,
        });
        let from_f = self.model_offset_px as f64;
        self.extend_trail(from_f, clamped as f64, t + remaining + 0.05);
        self.model_offset_px = clamped;
        self.navigation = Some((id, t + remaining));
    }

    fn start_navigation(&mut self, start: NavigationStart, t: f64, far_start: &mut bool) {
        let presented = self.presented_offset_px();
        let viewport = self.lines.viewport_px as f64;
        let target = self.clamp_to_range(start.target_offset_px);
        let target_val = target as f64;
        let from = if start.style == NavigationStyle::Carousel || (presented - target_val).abs() > viewport {
            self.clear_motion();
            let range = self.scroll_range();
            let cand = if presented < target_val { target_val - viewport } else { target_val + viewport };
            *far_start = true;
            cand.max(*range.start() as f64).min(*range.end() as f64)
        } else {
            self.model_offset_px as f64
        };
        self.content.add(SimResidual { amount: from - target_val, begin: t, curve: start.curve, kind: ContentResidualKind::Navigation });
        self.trail = None;
        self.extend_trail(from, target_val, t + start.curve.duration() + 0.05);
        self.model_offset_px = target;
        self.navigation = Some((start.id, t + start.curve.duration()));
    }

    fn extend_trail(&mut self, from: f64, to: f64, until: f64) {
        let low = from.min(to);
        let high = from.max(to);
        self.trail = match self.trail {
            Some((l, h, u)) if u > self.now() => Some((l.min(low), h.max(high), u.max(until))),
            _ => Some((low, high, until)),
        };
    }

    pub fn input(&mut self, input: SimInput) {
        match input {
            SimInput::Wheel(count) => {
                self.pending_wheel_px.push(self.lines.scale.px(curves::LINE_SCROLL_POINTS * (count as f64)));
            }
        }
    }

    pub fn step_input(&mut self) -> Option<PositionEvent> {
        if self.pending_wheel_px.is_empty() {
            return None;
        }
        let delta: Px = self.pending_wheel_px.drain(..).sum();
        if !self.content.is_empty() {
            let t = self.now();
            self.freeze_presentation(t);
            self.navigation = None;
            self.trail = None;
        }
        let next = self.model_offset_px + delta;
        self.model_offset_px = self.clamp_to_range(next);
        self.input_active_until = Some(self.now() + Self::WHEEL_SETTLE);
        self.realise();
        Some(PositionEvent::InputStep { kind: UserInputKind::Wheel, settle_after: Self::WHEEL_SETTLE })
    }

    fn freeze_presentation(&mut self, time: f64) {
        let exact = self.presented_offset_px();
        let range = self.scroll_range();
        self.content.remove_all();
        self.model_offset_px = exact.max(*range.start() as f64).min(*range.end() as f64).round() as Px;
        self.content.add(SimResidual {
            amount: exact - (self.model_offset_px as f64),
            begin: time,
            curve: Self::COMPENSATION_CURVE,
            kind: ContentResidualKind::Compensation,
        });
    }

    pub fn set_visible(&mut self, visible: bool) {
        self.is_visible = visible;
        if !visible {
            self.clear_motion();
            self.appearing.clear();
            self.trail = None;
        }
    }

    fn rescale(&mut self, scale: PixelScale) {
        let old_scale = self.lines.scale;
        let rows: Vec<RowSpec> = self
            .geometry
            .rows
            .iter()
            .map(|r| {
                let mut c = *r;
                c.set_height_px(old_scale.rescale(r.height_px(), scale));
                c
            })
            .collect();
        self.geometry.replace_all(rows);
        self.model_offset_px = old_scale.rescale(self.model_offset_px, scale);
        self.slack_px = old_scale.rescale(self.slack_px, scale);
        self.clear_motion();
    }

    fn clear_motion(&mut self) {
        self.content.remove_all();
        self.row_motions.clear();
        self.morphs.clear();
        self.ghosts.clear();
    }

    pub fn realise(&mut self) {
        let windows = self.viewport_windows(self.presented_offset_px(), true);
        let mut wanted = BTreeSet::new();
        for &(low, high) in &windows {
            for i in self.geometry.indices_overlapping(low, high) {
                wanted.insert(i);
            }
        }
        let t = self.now();
        let rm_keys: Vec<RowKey> = self.row_motions.keys().copied().collect();
        for key in rm_keys {
            let Some(index) = self.geometry.index_of(key) else { continue };
            if wanted.contains(&index) {
                continue;
            }
            let amounts = self.row_motions[&key].amounts(t);
            let top = (self.geometry.top_px_idx(index) as f64) + amounts.top;
            let h = self.geometry.row(index).height_px() as f64;
            if windows.iter().any(|&(low, high)| top + h + amounts.height > low && top < high) {
                wanted.insert(index);
            }
        }
        let wanted_keys: HashSet<RowKey> = wanted.iter().map(|&i| self.geometry.row(i).key).collect();
        let old_keys: Vec<RowKey> = self.layers.keys().copied().collect();
        for key in old_keys {
            if !wanted_keys.contains(&key) {
                self.layers.remove(&key);
                self.appearing.remove(&key);
            }
        }
        for index in wanted {
            let key = self.geometry.row(index).key;
            if !self.layers.contains_key(&key) {
                self.layers.insert(key, self.next_layer);
                self.next_layer += 1;
            }
        }
    }

    pub fn finish_begin_frame(&mut self) -> Option<PositionEvent> {
        if let Some((id, end)) = self.navigation {
            if self.now() >= end {
                self.navigation = None;
                return Some(PositionEvent::NavigationMotionEnded(id));
            }
        }
        None
    }

    pub fn end_frame(&mut self, anchor: Option<(RowKey, Px)>) -> FrameSample {
        let t = self.now();
        self.content.prune(t);
        self.row_motions.retain(|_, m| {
            m.prune(t);
            !m.is_empty()
        });
        self.morphs.retain(|_, m| !m.is_finished(t));
        self.ghosts.retain(|g| t - g.begin < Self::GHOST_FADE);
        self.appearing.retain(|_, &mut begin| t - begin < Self::APPEAR_FADE);
        if self.trail.is_some_and(|(_, _, until)| until <= t) {
            self.trail = None;
        }
        if self.input_active_until.is_some_and(|u| t >= u) {
            self.input_active_until = None;
        }
        let sample = self.sample(SamplePhase::Frame, None, anchor, &[]);
        self.realise();
        sample
    }

    pub fn opacity(&self, key: RowKey) -> f64 {
        self.appearing.get(&key).map_or(1.0, |&begin| ((self.now() - begin) / Self::APPEAR_FADE).clamp(0.0, 1.0))
    }

    pub fn sample(
        &mut self,
        phase: SamplePhase,
        sample_frame: Option<isize>,
        anchor: Option<(RowKey, Px)>,
        extra_keys: &[RowKey],
    ) -> FrameSample {
        let factor = self.lines.scale.factor() as f64;
        let t = self.now();
        let presented = self.presented_offset_px();
        let viewport = self.lines.viewport_px as f64;
        let mut rows = Vec::new();
        let mut blank_px = 0.0;
        if self.is_visible {
            let mut indices = BTreeSet::new();
            for i in self.geometry.indices_overlapping(presented - 0.5 * viewport, presented + 1.5 * viewport) {
                indices.insert(i);
            }
            let lkeys: Vec<RowKey> = self.layers.keys().copied().collect();
            for k in lkeys {
                if let Some(i) = self.geometry.index_of(k) {
                    indices.insert(i);
                }
            }
            for &k in extra_keys {
                if let Some(i) = self.geometry.index_of(k) {
                    indices.insert(i);
                }
            }
            if let Some((ak, _)) = anchor {
                if let Some(i) = self.geometry.index_of(ak) {
                    indices.insert(i);
                }
            }
            for index in indices {
                let row = self.geometry.row(index);
                let realised = self.layers.contains_key(&row.key);
                let motion = self.row_motions.get(&row.key).map_or(RowResidualAmounts::default(), |m| m.amounts(t));
                let model_top = self.geometry.top_px_idx(index) as f64;
                let height = row.height_px() as f64;
                rows.push(RowSample {
                    key: row.key.0,
                    index,
                    flags: row.flags,
                    layer: self.layers.get(&row.key).copied().unwrap_or(0),
                    model_top_pt: (model_top - (self.model_offset_px as f64)) / factor,
                    presented_top_pt: (model_top + motion.top - presented) / factor,
                    model_height_pt: height / factor,
                    presented_height_pt: (height + motion.height) / factor,
                    realised,
                    row_residual_pt: if realised { motion.top / factor } else { 0.0 },
                    morphing: realised && self.morphs.contains_key(&row.key),
                    opacity: if realised { self.opacity(row.key) } else { 0.0 },
                });
            }
            let low = presented + (self.lines.top_px as f64);
            let high = presented + (self.lines.bottom_px as f64);
            for index in self.geometry.indices_overlapping(low, high) {
                if !self.layers.contains_key(&self.geometry.row(index).key) {
                    let b = self.geometry.bottom_px_idx(index) as f64;
                    let top = self.geometry.top_px_idx(index) as f64;
                    blank_px += (b.min(high) - top.max(low)).max(0.0);
                }
            }
        }
        let departing = if self.is_visible {
            self.ghosts
                .iter()
                .map(|g| DepartingSample {
                    key: g.key.0,
                    layer: g.layer,
                    opacity: (g.start_opacity * (1.0 - (t - g.begin) / Self::GHOST_FADE)).max(0.0),
                })
                .collect()
        } else {
            Vec::new()
        };
        let anchor_sample = anchor.map(|(ak, pt_px)| {
            let point = pt_px as f64;
            let pres_y = self.presented_screen_y(ak, point).map(|v| v / factor);
            let model_y = self.geometry.top_px_of(ak).map(|top| ((top + pt_px - self.model_offset_px) as f64) / factor);
            let row_res = if self.layers.contains_key(&ak) {
                Some(self.row_motions.get(&ak).map_or(0.0, |m| m.amounts(t).top) / factor)
            } else {
                None
            };
            AnchorSample {
                key: ak.0,
                point_pt: point / factor,
                presented_y_pt: pres_y,
                model_y_pt: model_y,
                row_residual_pt: row_res,
                morphing: self.morphs.contains_key(&ak),
            }
        });
        FrameSample {
            frame: sample_frame.unwrap_or(self.frame),
            time: t,
            phase,
            is_visible: self.is_visible,
            top_pt: (self.lines.top_px as f64) / factor,
            bottom_pt: (self.lines.bottom_px as f64) / factor,
            pin_pt: (self.lines.pin_line_px() as f64) / factor,
            height_pt: viewport / factor,
            model_offset_pt: (self.model_offset_px as f64) / factor,
            presented_offset_pt: presented / factor,
            bottom_slack_pt: (self.slack_px as f64) / factor,
            rows,
            departing,
            mode: self.mode,
            anchor: anchor_sample,
            has_input: self.is_input_active() || self.mode.tracking.is_some(),
            is_navigating: self.navigation.is_some(),
            motions: self.running_motions(),
            blank_pt: blank_px / factor,
            scale: self.lines.scale.factor(),
            row_count: self.geometry.count(),
            window: self.window,
            pages_outstanding: Vec::new(),
        }
    }
}
