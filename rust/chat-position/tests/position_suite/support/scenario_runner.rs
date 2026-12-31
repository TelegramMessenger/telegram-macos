use std::collections::{HashMap, HashSet};

use telegram_chat_position::*;

use super::contract_referee::{ContractReferee, ReferenceDecision};
use super::curves::VirtualClock;
use super::frame_sample::{FrameSample, RowSample, SamplePhase, TransactionRecord};
use super::history_server::HistoryServer;
use super::invariants::{InvariantId, Violation};
use super::oracle::HistoryPositionOracle;
use super::position_sim::PositionSim;
use super::scenario::{
    reference_index, InsertSpec, JumpSpec, LocationSpec, OpeningSpec, RowRef, RowSelection, Scenario, ScenarioEvent, ScenarioStart, SimInput,
};
use super::sim_rows::LocationInverse;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct HighlightStartRecord {
    pub id: IntentId,
    pub key: RowKey,
    pub frame: isize,
    pub started_at: f64,
}

#[derive(Clone, Default)]
pub struct RunResult {
    pub samples: Vec<FrameSample>,
    pub records: Vec<TransactionRecord>,
    pub decisions: Vec<(Decision, isize)>,
    pub violations: Vec<Violation>,
    pub navigation_ends: Vec<(NavigationEnd, isize)>,
    pub highlight_starts: Vec<HighlightStartRecord>,
    pub intents: Vec<(Intent, isize)>,
    pub checks_by_invariant: HashMap<InvariantId, usize>,
}

impl RunResult {
    pub fn worst_blank_pt(&self) -> f64 {
        self.samples.iter().map(|s| s.blank_pt).fold(0.0, f64::max)
    }

    pub fn sample(&self, frame: isize) -> Option<&FrameSample> {
        self.samples.iter().rev().find(|s| s.frame == frame && s.phase == SamplePhase::Frame)
    }

    pub fn row(&self, key: RowKey, at_frame: isize) -> Option<&RowSample> {
        self.sample(at_frame).and_then(|s| s.row(key.0))
    }

    pub fn mode(&self, at_frame: isize) -> Option<ModeSummary> {
        self.sample(at_frame).map(|s| s.mode)
    }

    pub fn displacement(&self, key: RowKey, from_frame: isize, to_frame: isize) -> Option<f64> {
        let a = self.row(key, from_frame)?;
        let b = self.row(key, to_frame)?;
        Some(b.presented_top_pt - a.presented_top_pt)
    }

    pub fn jump_ids(&self) -> Vec<IntentId> {
        self.intents
            .iter()
            .filter_map(|(i, _)| if matches!(i.kind, IntentKind::Jump(_)) { Some(i.id) } else { None })
            .collect()
    }

    pub fn landing_frame(&self, jump: usize) -> Option<isize> {
        let ids = self.jump_ids();
        let id = *ids.get(jump)?;
        self.navigation_ends.iter().find(|(e, _)| e.id == id && e.landed).map(|(_, f)| *f)
    }
}

enum AnchorStep {
    Reshape(RowKey, LocationInverse),
    Rename(RowKey, RowKey),
    Regroup(Vec<(RowKey, Px)>, RowKey, LocationInverse),
}

pub struct ScenarioRunner {
    pub scenario: Scenario,
    pub sim: PositionSim,
    pub server: HistoryServer,
    pub oracle: HistoryPositionOracle,
    pub decider: PositionEngine,
    referee: Option<ContractReferee>,
    result: RunResult,
    frame: isize,
    queued: Vec<PositionTransaction>,
    anchor: Option<(RowKey, Px)>,
    last_location_intent: Option<Intent>,
    minted_keys: i64,
    in_flight_pages: Vec<PageDirection>,
}

impl ScenarioRunner {
    pub fn new(scenario: Scenario, decider: PositionEngine, referee: Option<ContractReferee>) -> Self {
        let clock = VirtualClock::new(PositionTime::new(1_000.0 - VirtualClock::FRAME));
        let sim = PositionSim::new(&scenario.world, clock);
        let server = HistoryServer::new(&scenario.world);
        Self {
            scenario,
            sim,
            server,
            oracle: HistoryPositionOracle::new(),
            decider,
            referee,
            result: RunResult::default(),
            frame: -1,
            queued: Vec::new(),
            anchor: None,
            last_location_intent: None,
            minted_keys: 800_000,
            in_flight_pages: Vec::new(),
        }
    }

    pub fn run(&mut self) -> RunResult {
        self.start();
        let total_frames = self.scenario.frames;
        for f in 0..total_frames {
            self.frame = f as isize;
            self.sim.frame = f as isize;
            let limit = self.sim.clock.now.adding(VirtualClock::FRAME);
            while let Some(req) = self.sim.clock.pop_due(limit) {
                self.handle(PositionEvent::Timer(req));
            }
            self.sim.clock.finish_advance(limit);
            if let Some(ev) = self.sim.finish_begin_frame() {
                self.handle(ev);
            }
            let due = self.server.deliver_due(f as isize);
            self.queued.extend(due);
            let frame_events = self.scenario.events.get(&f).cloned().unwrap_or_default();
            for event in frame_events {
                self.dispatch(&event);
            }
            self.drain();
            if let Some(ev) = self.sim.step_input() {
                self.handle(ev);
            }
            if self.sim.is_input_active() {
                self.handle(PositionEvent::Frame);
            }
            let sample = self.sim.end_frame(self.anchor);
            let ann = self.annotated(sample);
            self.observe(ann);
        }
        self.result.violations = self.oracle.finish();
        self.result.checks_by_invariant = self.oracle.checks_by_invariant.clone();
        self.result.clone()
    }

    fn open_with(&mut self, placement: OpeningPlacement, highlight: Option<HighlightRequest>) {
        let id = self.decider.mint_intent_id();
        let intent = Intent::new(id, IntentKind::Open(Opening::new(placement, highlight)));
        self.remember(intent);
        let tx = PositionTransaction {
            ops: vec![RowOp::ReplaceWindow(self.scenario.world.loaded_specs())],
            window: Some(self.scenario.world.window_edges()),
            lines: Some(self.scenario.world.lines()),
            intents: vec![intent],
            cause: TransactionCause::Opening,
            ..PositionTransaction::new()
        };
        self.apply(tx);
    }

    fn start(&mut self) {
        let start = self.scenario.start;
        match start {
            ScenarioStart::Open(OpeningSpec::Newest) | ScenarioStart::Pinned => self.open_with(OpeningPlacement::Newest, None),
            ScenarioStart::Open(OpeningSpec::Unread(row)) => {
                let k = RowKey(self.scenario.world.history[row].key);
                self.open_with(OpeningPlacement::Unread { divider: k }, None);
            }
            ScenarioStart::Open(OpeningSpec::Saved(row, distance)) => {
                let r = &self.scenario.world.history[row];
                let dpx = self.scenario.world.scale().px(distance);
                self.open_with(OpeningPlacement::Saved { key: RowKey(r.key), distance_px: dpx, order: r.order }, None);
            }
            ScenarioStart::Open(OpeningSpec::Focus(row, rect)) => {
                let k = RowKey(self.scenario.world.history[row].key);
                self.open_with(OpeningPlacement::Focus(k, rect), Some(HighlightRequest::new(HighlightKind::Message, 0)));
            }
            ScenarioStart::Open(OpeningSpec::AnchorOnly(row)) => {
                let k = RowKey(self.scenario.world.history[row].key);
                self.open_with(OpeningPlacement::AnchorOnly(k), None);
            }
            ScenarioStart::Open(OpeningSpec::Oldest) => self.open_with(OpeningPlacement::Oldest, None),
            ScenarioStart::Reading(row, offset) => {
                let r = &self.scenario.world.history[row];
                let dpx = self.scenario.world.scale().px(-offset);
                self.open_with(OpeningPlacement::Saved { key: RowKey(r.key), distance_px: dpx, order: r.order }, None);
                self.sim.input(SimInput::Wheel(0));
                if let Some(ev) = self.sim.step_input() {
                    self.handle(ev);
                }
            }
            ScenarioStart::Held(row, placement) => {
                let k = self.scenario.world.history[row].key;
                self.open_with(OpeningPlacement::Newest, None);
                self.dispatch(&ScenarioEvent::Jump(
                    RowRef::Key(k),
                    JumpSpec { placement, rect: None, animated: false, highlight: None, skips_when_fully_visible: true },
                ));
                self.drain();
            }
        }
    }

    fn key(&self, r: RowRef) -> Option<RowKey> {
        match r {
            RowRef::R(index) => self.scenario.world.history.get(index).map(|w| RowKey(w.key)),
            RowRef::Key(raw) => Some(RowKey(raw)),
            RowRef::Newest => self.sim.keys().last().copied(),
        }
    }

    fn remember(&mut self, intent: Intent) {
        self.result.intents.push((intent, self.frame));
        if matches!(intent.kind, IntentKind::Open(_) | IntentKind::Jump(_)) {
            self.last_location_intent = Some(intent);
        }
    }

    fn intent_tx(&mut self, kind: IntentKind) -> PositionTransaction {
        let made = Intent::new(self.decider.mint_intent_id(), kind);
        self.remember(made);
        PositionTransaction { intents: vec![made], cause: TransactionCause::History, ..PositionTransaction::new() }
    }

    fn location(&self, spec: LocationSpec) -> ChangeLocation {
        match spec {
            LocationSpec::End => ChangeLocation::End,
            LocationSpec::Start => ChangeLocation::Start,
            LocationSpec::At(y) => ChangeLocation::At(self.sim.lines.scale.px(y)),
            LocationSpec::Whole => ChangeLocation::Whole,
        }
    }

    fn insert_point(&mut self, spec: InsertSpec) -> Option<InsertPoint> {
        match spec {
            InsertSpec::Before(r) => {
                let k = self.key(r)?;
                self.sim.geometry.top_px_of(k).map(|_| InsertPoint::Before(k))
            }
            InsertSpec::After(r) => {
                let k = self.key(r)?;
                self.sim.geometry.top_px_of(k).map(|_| InsertPoint::After(k))
            }
        }
    }

    fn edit(&mut self, ops: Vec<RowOp>, cause: TransactionCause) -> PositionTransaction {
        self.server.record(&ops);
        PositionTransaction { ops, cause, ..PositionTransaction::new() }
    }

    fn jump_tx(&mut self, target: JumpTarget, spec: JumpSpec) -> PositionTransaction {
        self.intent_tx(IntentKind::Jump(Jump::new(
            target,
            spec.placement,
            spec.rect,
            spec.animated,
            spec.highlight.map(|k| HighlightRequest::new(k, 0)),
            spec.skips_when_fully_visible,
        )))
    }

    fn transaction(&mut self, event: &ScenarioEvent) -> Option<PositionTransaction> {
        let scale = self.sim.lines.scale;
        match event {
            ScenarioEvent::Insert { count, height_pt, at } => {
                let point = self.insert_point(*at)?;
                let mut specs = Vec::with_capacity(*count);
                for i in 0..*count {
                    self.minted_keys += 1;
                    specs.push(RowSpec::new(
                        RowKey(self.minted_keys),
                        scale.height_px(*height_pt),
                        RowFlags::EMPTY,
                        HistoryOrder::new(0, i as i32),
                        false,
                    ));
                }
                Some(self.edit(vec![RowOp::Insert { rows: specs, at: point }], TransactionCause::History))
            }
            ScenarioEvent::Incoming { height_pt } => {
                self.minted_keys += 1;
                self.server.incoming(self.minted_keys, *height_pt)
            }
            ScenarioEvent::Delete(refs) => {
                let keys: Vec<RowKey> = refs.iter().filter_map(|&r| self.key(r)).collect();
                Some(self.edit(vec![RowOp::Delete(keys)], TransactionCause::History))
            }
            ScenarioEvent::Grow { target, by_pt, at, by_user } => {
                let k = self.key(*target)?;
                let h = self.sim.geometry.row_of(k)?.height_px();
                let loc = self.location(*at);
                Some(self.edit(
                    vec![RowOp::Update {
                        key: k,
                        height_px: h + scale.px(*by_pt),
                        location: loc,
                        order: None,
                        by_user: *by_user,
                    }],
                    TransactionCause::History,
                ))
            }
            ScenarioEvent::SetHeight { target, pt, at } => {
                let k = self.key(*target)?;
                let loc = self.location(*at);
                Some(self.edit(
                    vec![RowOp::Update {
                        key: k,
                        height_px: scale.height_px(*pt),
                        location: loc,
                        order: None,
                        by_user: false,
                    }],
                    TransactionCause::History,
                ))
            }
            ScenarioEvent::Rename { target, to_key } => {
                let k = self.key(*target)?;
                Some(self.edit(vec![RowOp::Rename { key: k, to: RowKey(*to_key) }], TransactionCause::History))
            }
            ScenarioEvent::Regroup { members, into_key, height_pt } => {
                let keys: Vec<RowKey> = members.iter().filter_map(|&r| self.key(r)).collect();
                let first = *keys.first()?;
                let index = self.server.index_of(first)?;
                let order = self.server.history[index].order;
                Some(self.edit(
                    vec![RowOp::Regroup {
                        members: keys,
                        into: RowSpec::new(RowKey(*into_key), scale.height_px(*height_pt), RowFlags::EMPTY, order, false),
                        location: ChangeLocation::Whole,
                    }],
                    TransactionCause::History,
                ))
            }
            ScenarioEvent::Move { target, to } => {
                let k = self.key(*target)?;
                let point = self.insert_point(*to)?;
                Some(self.edit(vec![RowOp::Move { key: k, to: point, order: None }], TransactionCause::History))
            }
            ScenarioEvent::ReplaceWindow(range) => {
                let specs = self.server.set_loaded(range.clone());
                Some(PositionTransaction {
                    ops: vec![RowOp::ReplaceWindow(specs)],
                    window: Some(self.server.window_edges()),
                    cause: TransactionCause::Remainder,
                    ..PositionTransaction::new()
                })
            }
            ScenarioEvent::Reflow { rows, factor } => {
                let keys: Vec<RowKey> = match rows {
                    RowSelection::All => self.sim.keys(),
                    RowSelection::Rows(refs) => refs.iter().filter_map(|&r| self.key(r)).collect(),
                };
                let mut ops = Vec::new();
                for k in keys {
                    if let Some(row) = self.sim.geometry.row_of(k) {
                        let new_h = ((row.height_px() as f64) * factor).round() as Px;
                        ops.push(RowOp::Update {
                            key: k,
                            height_px: new_h,
                            location: ChangeLocation::Reflow,
                            order: None,
                            by_user: false,
                        });
                    }
                }
                Some(self.edit(ops, TransactionCause::Width))
            }
            ScenarioEvent::Jump(r, spec) => self.key(*r).map(|k| self.jump_tx(JumpTarget::Loaded(k), *spec)),
            ScenarioEvent::JumpUnloaded(index, spec) => Some(self.jump_tx(JumpTarget::Unloaded(HistoryRef((*index).max(0) as u64)), *spec)),
            ScenarioEvent::GoDown => Some(self.intent_tx(IntentKind::GoDown)),
            ScenarioEvent::ToNewest => Some(self.intent_tx(IntentKind::ToNewest(ToNewest::new(true, ToNewestReason::Other)))),
            ScenarioEvent::ToOldest => Some(self.intent_tx(IntentKind::ToOldest { animated: true })),
            ScenarioEvent::Reselect => Some(self.intent_tx(IntentKind::Reselect)),
            ScenarioEvent::KeepInPlace(r) => self.key(*r).map(|k| self.intent_tx(IntentKind::KeepInPlace(k))),
            ScenarioEvent::PromptHold(r, gap) => self.key(*r).map(|k| self.intent_tx(IntentKind::PromptHold { key: k, gap_px: scale.px(*gap) })),
            ScenarioEvent::Insets { top_pt, bottom_pt, curve } => {
                let mut lines = self.sim.lines;
                if let Some(t) = top_pt {
                    lines.top_px = scale.px(*t);
                }
                if let Some(b) = bottom_pt {
                    lines.bottom_px = scale.px(*b);
                }
                Some(PositionTransaction { lines: Some(lines), lines_curve: *curve, cause: TransactionCause::Insets, ..PositionTransaction::new() })
            }
            ScenarioEvent::Viewport(height) => {
                let mut lines = self.sim.lines;
                let delta = scale.px(*height) - lines.viewport_px;
                lines.viewport_px += delta;
                lines.bottom_px += delta;
                Some(PositionTransaction { lines: Some(lines), cause: TransactionCause::Insets, ..PositionTransaction::new() })
            }
            ScenarioEvent::Scale(factor) => {
                let o = self.sim.lines;
                let n = PixelScale::new(*factor);
                let lines = Lines::new(
                    o.scale.rescale(o.viewport_px, n),
                    o.scale.rescale(o.top_px, n),
                    o.scale.rescale(o.bottom_px, n),
                    o.scale.rescale(o.rest_gap_px, n),
                    o.scale.rescale(o.top_clearance_px, n),
                    n,
                );
                Some(PositionTransaction { lines: Some(lines), cause: TransactionCause::Scale, ..PositionTransaction::new() })
            }
            ScenarioEvent::ReSetLocation => self.last_location_intent.map(|i| PositionTransaction {
                intents: vec![i],
                cause: TransactionCause::History,
                ..PositionTransaction::new()
            }),
            ScenarioEvent::Input(_) | ScenarioEvent::Hide | ScenarioEvent::Show => None,
        }
    }

    fn dispatch(&mut self, event: &ScenarioEvent) {
        match *event {
            ScenarioEvent::Input(input) => {
                self.drain();
                self.sim.input(input);
            }
            ScenarioEvent::Hide => {
                self.drain();
                self.sim.set_visible(false);
                self.handle(PositionEvent::Visibility(false));
            }
            ScenarioEvent::Show => {
                self.drain();
                self.sim.set_visible(true);
                self.handle(PositionEvent::Visibility(true));
            }
            _ => {
                if let Some(t) = self.transaction(event) {
                    self.queued.push(t);
                    if !self.scenario.coalesces_per_frame {
                        self.drain();
                    }
                }
            }
        }
    }

    fn drain(&mut self) {
        if self.queued.is_empty() {
            return;
        }
        let parts = std::mem::take(&mut self.queued);
        self.in_flight_pages = Self::page_directions(&parts);
        if self.scenario.coalesces_per_frame {
            self.apply(Self::merge(&parts));
        } else {
            for part in parts {
                self.apply(part);
            }
        }
        self.in_flight_pages.clear();
    }

    fn page_directions(parts: &[PositionTransaction]) -> Vec<PageDirection> {
        parts
            .iter()
            .filter_map(|p| match p.cause {
                TransactionCause::PageOlder => Some(PageDirection::Older),
                TransactionCause::PageNewer => Some(PageDirection::Newer),
                _ => None,
            })
            .collect()
    }

    pub fn merge(parts: &[PositionTransaction]) -> PositionTransaction {
        let mut merged = PositionTransaction::new();
        let mut all_instant = true;
        let mut curve: Option<TransactionAnimation> = None;
        for part in parts {
            merged.ops.extend(part.ops.iter().cloned());
            merged.intents.extend(part.intents.iter().copied());
            merged.resolutions.extend(part.resolutions.iter().copied());
            if let Some(lines) = part.lines {
                merged.lines = Some(lines);
                merged.lines_curve = part.lines_curve;
            }
            if let Some(window) = part.window {
                merged.window = Some(window);
            }
            if merged.cause == TransactionCause::History || merged.cause == TransactionCause::Loading {
                merged.cause = part.cause;
            }
            if part.animation != TransactionAnimation::Instant {
                all_instant = false;
            }
            if curve.is_none() && matches!(part.animation, TransactionAnimation::Curve(_)) {
                curve = Some(part.animation);
            }
        }
        merged.animation = if all_instant && !parts.is_empty() {
            TransactionAnimation::Instant
        } else {
            curve.unwrap_or(TransactionAnimation::Structural)
        };
        merged
    }

    fn anchor_before_ops(&self, key: RowKey, point_px: Px, transaction: Option<&PositionTransaction>) -> Option<(RowKey, Px)> {
        let ops: &[RowOp] = transaction.map_or(&[], |tx| tx.ops.as_slice());
        if ops.is_empty() {
            return Some((key, point_px));
        }
        let mut keys = self.sim.keys();
        let mut heights: HashMap<RowKey, Px> = self.sim.geometry.rows.iter().map(|r| (r.key, r.height_px())).collect();
        let mut steps: Vec<AnchorStep> = Vec::new();
        for op in ops {
            match op {
                RowOp::Insert { rows: specs, at } => {
                    let idx = reference_index(*at, 0..keys.len(), |k| keys.iter().position(|&x| x == k));
                    keys.splice(idx..idx, specs.iter().map(|s| s.key));
                    for spec in specs {
                        heights.insert(spec.key, spec.height_px());
                    }
                }
                RowOp::Delete(removed) => {
                    let gone: HashSet<RowKey> = removed.iter().copied().collect();
                    keys.retain(|k| !gone.contains(k));
                }
                RowOp::Update { key: k, height_px, location, .. } => {
                    if !keys.contains(k) {
                        continue;
                    }
                    let Some(&old) = heights.get(k) else { continue };
                    let stored = RowSpec::storable_height(*height_px);
                    steps.push(AnchorStep::Reshape(*k, LocationInverse { location: *location, old_height_px: old, new_height_px: stored }));
                    heights.insert(*k, stored);
                }
                RowOp::Rename { key: k, to } => {
                    let Some(i) = keys.iter().position(|x| x == k) else { continue };
                    if keys.contains(to) {
                        continue;
                    }
                    keys[i] = *to;
                    if let Some(&h) = heights.get(k) {
                        heights.insert(*to, h);
                    }
                    steps.push(AnchorStep::Rename(*k, *to));
                }
                RowOp::Regroup { members, into, location } => {
                    let mut indices: Vec<usize> = members.iter().filter_map(|m| keys.iter().position(|k| k == m)).collect();
                    indices.sort_unstable();
                    let Some(&first) = indices.first() else { continue };
                    let run: Vec<(RowKey, Px)> = indices.iter().map(|&i| (keys[i], heights.get(&keys[i]).copied().unwrap_or(0))).collect();
                    let run_sum: Px = run.iter().map(|(_, h)| *h).sum();
                    steps.push(AnchorStep::Regroup(
                        run,
                        into.key,
                        LocationInverse { location: *location, old_height_px: run_sum, new_height_px: into.height_px() },
                    ));
                    for &i in indices.iter().rev() {
                        keys.remove(i);
                    }
                    keys.insert(first, into.key);
                    heights.insert(into.key, into.height_px());
                }
                RowOp::ReplaceWindow(specs) => {
                    let present: HashSet<RowKey> = keys.iter().copied().collect();
                    for spec in specs {
                        if present.contains(&spec.key) {
                            if let Some(&old) = heights.get(&spec.key) {
                                if old != spec.height_px() {
                                    steps.push(AnchorStep::Reshape(
                                        spec.key,
                                        LocationInverse { location: ChangeLocation::Whole, old_height_px: old, new_height_px: spec.height_px() },
                                    ));
                                }
                            }
                        }
                        heights.insert(spec.key, spec.height_px());
                    }
                    keys = specs.iter().map(|s| s.key).collect();
                }
                RowOp::Move { key: k, to, .. } => {
                    let Some(i) = keys.iter().position(|x| x == k) else { continue };
                    keys.remove(i);
                    let idx = reference_index(*to, 0..keys.len(), |x| keys.iter().position(|&y| y == x));
                    keys.insert(idx, *k);
                }
                RowOp::SetFlags(_, _) => {}
            }
        }
        let mut current = key;
        let mut point = point_px as f64;
        for step in steps.iter().rev() {
            match step {
                AnchorStep::Reshape(k, inv) if *k == current => {
                    if inv.collapses(point) {
                        return None;
                    }
                    let old = inv.old_point(point);
                    let remapped = inv.location.map(old.round() as Px, inv.old_height_px, inv.new_height_px) as f64;
                    if (remapped - point).abs() > 1.0 {
                        return None;
                    }
                    point = old;
                }
                AnchorStep::Rename(from, to) if *to == current => current = *from,
                AnchorStep::Regroup(members, into, inv) if *into == current => {
                    let Some(&(last_key, _)) = members.last() else { continue };
                    let run = inv.old_point(point);
                    let mut holder_key = last_key;
                    let mut holder_offset: f64 = members[..members.len() - 1].iter().map(|(_, h)| *h as f64).sum();
                    let mut offset = 0.0;
                    for &(mk, mh) in members {
                        let h = mh as f64;
                        if run < offset + h {
                            holder_key = mk;
                            holder_offset = offset;
                            break;
                        }
                        offset += h;
                    }
                    current = holder_key;
                    point = run - holder_offset;
                }
                _ => {}
            }
        }
        Some((current, point.round() as Px))
    }

    fn apply(&mut self, transaction: PositionTransaction) {
        let t = self.sim.clock.now;
        let snapshot = self.sim.snapshot(t);
        let reference = self.referee.as_mut().map(|r| r.apply(&transaction, &self.sim));
        let decision = self.decider.apply(&transaction, snapshot);
        self.commit(decision, Some(&transaction), reference);
    }

    fn handle(&mut self, event: PositionEvent) {
        let t = self.sim.clock.now;
        let snapshot = self.sim.snapshot(t);
        let reference = self.referee.as_mut().map(|r| r.handle(event, &self.sim));
        let decision = self.decider.handle(event, snapshot);
        if matches!(event, PositionEvent::Frame)
            && decision.offset_px == self.sim.model_offset_px
            && decision.mode == self.sim.mode
            && decision.highlights.is_empty()
            && decision.ended.is_empty()
            && decision.timers.is_empty()
            && decision.requests.is_empty()
            && matches!(decision.navigation, NavigationCommand::None)
        {
            return;
        }
        self.commit(decision, None, reference);
    }

    fn commit(&mut self, decision: Decision, transaction: Option<&PositionTransaction>, proposed: Option<ReferenceDecision>) {
        let (anchor_before, anchor_after) = match decision.anchor {
            DecisionAnchor::Point(a) => match self.anchor_before_ops(a.key, a.point_px, transaction) {
                Some(before) => (Some(before), Some((a.key, a.point_px))),
                None => (None, None),
            },
            _ => (None, None),
        };
        let touched = Self::touched_keys(transaction);
        let before_raw = self.sim.sample(SamplePhase::BeforeUpdate, Some(self.frame), anchor_before, &touched);
        let before = self.annotated(before_raw);
        self.observe(before.clone());
        self.sim.apply(&decision, transaction, self.frame);
        let reference = proposed.map(|p| match self.referee.as_ref() {
            Some(r) => r.refine(p, &decision, &before, anchor_after, &mut self.sim),
            None => p,
        });
        for &req in &decision.requests {
            self.server.handle(req, self.frame);
        }
        for &end in &decision.ended {
            self.result.navigation_ends.push((end, self.frame));
        }
        for &cmd in &decision.highlights {
            if let HighlightCommand::Start(s) = cmd {
                self.result.highlight_starts.push(HighlightStartRecord {
                    id: s.id,
                    key: s.key,
                    frame: self.frame,
                    started_at: s.started_at.seconds,
                });
            }
        }
        self.result.records.push(self.sim.last_record.clone());
        self.result.decisions.push((decision, self.frame));
        self.oracle.observe_record(self.sim.last_record.clone(), reference);
        self.anchor = anchor_after;
        let after_raw = self.sim.sample(SamplePhase::AfterUpdate, Some(self.frame), anchor_after, &touched);
        let after = self.annotated(after_raw);
        self.observe(after);
    }

    fn touched_keys(transaction: Option<&PositionTransaction>) -> Vec<RowKey> {
        let mut keys = Vec::new();
        let Some(tx) = transaction else { return keys };
        for op in &tx.ops {
            match op {
                RowOp::Insert { rows: specs, at } => {
                    keys.extend(specs.iter().map(|s| s.key));
                    if let InsertPoint::After(k) | InsertPoint::Before(k) = *at {
                        keys.push(k);
                    }
                }
                RowOp::Delete(removed) => keys.extend_from_slice(removed),
                RowOp::Update { key, .. } | RowOp::SetFlags(key, _) => keys.push(*key),
                RowOp::Rename { key, to } => {
                    keys.push(*key);
                    keys.push(*to);
                }
                RowOp::Regroup { members, into, .. } => {
                    keys.extend_from_slice(members);
                    keys.push(into.key);
                }
                RowOp::Move { key, to, .. } => {
                    keys.push(*key);
                    if let InsertPoint::After(n) | InsertPoint::Before(n) = *to {
                        keys.push(n);
                    }
                }
                RowOp::ReplaceWindow(_) => {}
            }
        }
        keys
    }

    fn annotated(&self, mut sample: FrameSample) -> FrameSample {
        let mut pages = self.server.outstanding_pages();
        pages.extend_from_slice(&self.in_flight_pages);
        pages.extend(Self::page_directions(&self.queued));
        sample.pages_outstanding = pages;
        sample
    }

    fn observe(&mut self, sample: FrameSample) {
        self.result.samples.push(sample.clone());
        self.oracle.observe_sample(sample);
    }
}
