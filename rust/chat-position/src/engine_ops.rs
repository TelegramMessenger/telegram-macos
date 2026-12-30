use crate::anchor::{Anchor, Line, PresentedPoint, ScreenAnchor};
use crate::change_location::ChangeLocation;
use crate::configuration::MotionPolicy;
use crate::decision::{DecisionAnchor, HoldRelease, Motion, PinFollow};
use crate::engine::{DecisionBuilder, PositionEngine};
use crate::engine_resolve::{Governing, LinesChange};
use crate::events::PageDirection;
use crate::mode::{HoldReason, Mode, OpeningKind};
use crate::navigation::TrackedPoints;
use crate::pages::PageRequests;
use crate::placement::PinTarget;
use crate::row_geometry::RowHit;
use crate::rows::{HistoryOrder, RowKey, RowSpec};
use crate::snapshot::Snapshot;
use crate::transaction::{InsertPoint, PositionTransaction, RowOp, TransactionAnimation, TransactionCause};
use crate::units::{PixelScale, Px, clamp_i128};

impl PositionEngine {
    pub(crate) fn apply_transaction(&mut self, t: &PositionTransaction, s: &mut Snapshot, out: &mut DecisionBuilder) {
        let offset_before = self.offset;
        let slack_before = self.slack;
        let mut change: Option<LinesChange> = None;
        if let Some(new_lines) = t.lines {
            if new_lines != self.current_lines {
                let scale_changed = new_lines.scale != self.current_lines.scale;
                if scale_changed {
                    self.rescale(new_lines.scale, s);
                }
                change =
                    Some(LinesChange { old: self.current_lines, new: new_lines, curve: t.lines_curve, scale_changed });
            }
        }
        if let (Mode::Held(hold), Some(ch)) = (self.mode, change)
            && !hold.allows_bottom_slack
            && ch.new.pin_line_px() < ch.old.pin_line_px()
            && let Mode::Pinned(pin) = self.resting_mode(self.offset)
        {
            out.release(HoldRelease::YieldAtNewestEdge);
            self.mode = Mode::Pinned(pin);
        }
        let fresh = self.ledger.admit(&t.intents);
        if !fresh.is_empty() || self.is_pinned() || self.offset != self.oldest_edge_offset() {
            self.short_of_start = 0;
        }
        if !fresh.is_empty() {
            out.decision.applied_intents = fresh.iter().map(|i| i.id).collect();
        }
        let resolution = self.navigation.and_then(|nav| {
            if nav.is_awaiting() { t.resolutions.iter().copied().find(|r| r.intent_id() == nav.id) } else { None }
        });
        out.resolution = resolution;
        let was_gliding = self.navigation.is_some_and(|n| n.is_gliding());
        let (governing, source) = self.governing_plan(&fresh, resolution);
        let mut ops = t.ops.as_slice();
        while let [RowOp::Update { key, height_px, order: Some(order), .. }, rest @ ..] = ops
            && self.geometry.update_order_if_same_height(*key, *height_px, *order)
        {
            ops = rest;
        }
        let suspends = was_gliding && (governing == Governing::Navigation || !ops.is_empty());
        let base = if suspends { self.clamp_to_range(s.presented_offset_px) } else { self.offset };
        out.suspended = suspends;
        let pin_row_before = if self.is_pinned() && change.is_none() {
            self.geometry.last_pin_target(self.configuration.anchor_scan_limit)
        } else {
            None
        };
        let count_before = self.geometry.count();
        let mut tracked = self.make_tracked(source, *s, base);
        let follows_newest = self.follows_newest_edge(t, change, governing);
        if follows_newest {
            tracked.viewport = self.capture(self.offset);
        }
        if let Some(ch) = change {
            self.reexpress(ch, &mut tracked);
            self.current_lines = ch.new;
        }
        self.apply_ops(ops, &mut tracked, base, out);
        self.write_back(&tracked, out);
        if let Some(window) = t.window {
            if window != self.edges {
                self.pages = PageRequests::default();
            }
            self.edges = window;
        }
        if t.cause == TransactionCause::PageOlder {
            self.pages.settle(PageDirection::Older);
        }
        if t.cause == TransactionCause::PageNewer {
            self.pages.settle(PageDirection::Newer);
        }
        let mut w = match governing {
            Governing::First => self.resolve_first(out),
            Governing::Intent => self.apply_intents(&fresh, &mut tracked, *s, base, out),
            Governing::WindowArrived(_) => match resolution {
                Some(res) => self.start_after_window(res, &tracked, *s, base, out),
                None => self.resolve_by_mode(out),
            },
            Governing::Navigation => self.reaim(&tracked, *s, out),
            Governing::Tracking => {
                let instant = self.instant_point(&tracked);
                out.set_anchor(instant.anchor);
                instant.offset_px
            }
            Governing::Held | Governing::Pinned | Governing::Reading => self.resolve_by_mode(out),
        };
        if let Some(ch) = change {
            w = self.after_lines(ch, w, out);
            if self.short_of_start > 0 {
                w = clamp_i128((w as i128) - (self.short_of_start as i128));
                self.rebase_mode_anchor(w);
            }
            self.short_of_start =
                if self.is_pinned() { 0 } else { clamp_i128((self.oldest_edge_offset() as i128) - (w as i128)).max(0) };
        }
        if self.tracking.is_none() && !self.navigation.is_some_and(|n| n.is_gliding()) {
            w = self.clamp_and_transition(w, out);
        }
        self.offset = w;
        if self.is_pinned() && !self.edges.contains_newest {
            self.mode = Mode::reading_or_empty(self.capture(w));
        }
        self.update_slack();
        if !out.anchor_set {
            let mut set_pin_point = false;
            if let Mode::Pinned(pin) = self.mode {
                if let Some(before) = pin_row_before {
                    if self.tracking.is_none()
                        && !self.navigation.is_some_and(|n| n.is_gliding())
                        && pin == PinTarget::TUCKED
                    {
                        if let Some(after) = self.geometry.last_pin_target(self.configuration.anchor_scan_limit) {
                            if after.key() == before.key()
                                && after.height_px() == before.height_px()
                                && self.geometry.count() - after.index() == count_before - before.index()
                            {
                                let sy =
                                    clamp_i128((after.top_px() as i128) + (after.height_px() as i128) - (w as i128));
                                out.set_anchor(DecisionAnchor::Point(ScreenAnchor::new(
                                    after.key(),
                                    after.index(),
                                    after.height_px(),
                                    sy,
                                )));
                                set_pin_point = true;
                            }
                        }
                    }
                }
            }
            if !set_pin_point {
                out.set_anchor(self.declared_mode_anchor());
            }
        }
        self.select_motion(Some(t), change, offset_before, out);
        if follows_newest {
            self.select_pin_follow(&tracked, out);
        }
        out.decision.changes_geometry = !ops.is_empty() || change.is_some() || self.slack != slack_before;
    }

    pub(crate) fn rescale(&mut self, scale: PixelScale, s: &mut Snapshot) {
        let old = self.current_lines.scale;
        self.geometry.rescale(old, scale);
        if let Some(mut nav) = self.navigation {
            nav.rescale(old, scale);
            self.navigation = Some(nav);
        }
        self.offset = old.rescale(self.offset, scale);
        self.slack = old.rescale(self.slack, scale);
        self.short_of_start = old.rescale(self.short_of_start, scale);
        let rescaled =
            |a: Anchor| Anchor::new(a.key, old.rescale(a.point_px, scale), a.line, old.rescale(a.distance_px, scale));
        if let Mode::Pinned(pin) = self.mode {
            self.mode = Mode::Pinned(PinTarget::new(old.rescale(pin.revealed_trailing_px, scale)));
        } else {
            self.mode = self.mode.mapping_anchor(rescaled);
        }
        s.model_offset_px = old.rescale(s.model_offset_px, scale);
        s.presented_offset_px = old.rescale(s.presented_offset_px, scale);
        if let Some(top) = s.top {
            s.top = Some(PresentedPoint::new(
                top.key,
                old.rescale(top.point_px, scale),
                old.rescale(top.screen_y_px, scale),
            ));
        }
        let mut lines = self.current_lines;
        lines.viewport_px = old.rescale(lines.viewport_px, scale);
        lines.top_px = old.rescale(lines.top_px, scale);
        lines.bottom_px = old.rescale(lines.bottom_px, scale);
        lines.rest_gap_px = old.rescale(lines.rest_gap_px, scale);
        lines.top_clearance_px = old.rescale(lines.top_clearance_px, scale);
        lines.scale = scale;
        self.current_lines = lines;
    }

    pub(crate) fn reexpress(&self, change: LinesChange, tracked: &mut TrackedPoints) {
        let old = self.current_lines;
        let new = change.new;
        let shift = change.viewport_delta();
        let moved = |mut copy: Anchor| {
            copy.distance_px = clamp_i128(
                (old.y(copy.line) as i128) + (copy.distance_px as i128) + (shift as i128) - (new.y(copy.line) as i128),
            );
            copy
        };
        tracked.instant = tracked.instant.map(moved);
        tracked.mode = tracked.mode.map(moved);
    }

    pub(crate) fn after_lines(&mut self, change: LinesChange, w: Px, out: &mut DecisionBuilder) -> Px {
        let lines = self.current_lines;
        if change.pin_delta() != 0 && self.is_pinned() && change.viewport_delta() == 0 {
            out.lines_move_content = true;
        }
        if let Mode::Reading(anchor) = self.mode {
            if change.viewport_delta() < 0 && !self.navigation.is_some_and(|n| n.is_gliding()) {
                if let Some(hit) = self.geometry.hit(anchor.key) {
                    if clamp_i128((hit.bottom_px() as i128) - (w as i128)) <= lines.top_px {
                        if let Some(captured) = self.capture(w) {
                            self.mode = Mode::Reading(captured);
                        }
                    }
                }
            }
        }
        let Mode::Held(mut hold) = self.mode else {
            return w;
        };
        if self.navigation.is_some_and(|n| n.is_gliding()) {
            return w;
        }
        let Some(hit) = self.geometry.hit(hold.anchor.key) else {
            return w;
        };
        let screen_top = clamp_i128((hit.top_px() as i128) - (w as i128));
        let screen_bottom = clamp_i128((hit.bottom_px() as i128) - (w as i128));
        if matches!(hold.reason, HoldReason::Opening(_, OpeningKind::Unread))
            && change.top_delta() > 0
            && screen_top >= change.old.top_px
            && screen_top < lines.top_px
        {
            hold.anchor = Anchor::new(hit.key(), 0, Line::Top, 0);
            self.mode = Mode::Held(hold);
            out.lines_move_content = true;
            return clamp_i128((hit.top_px() as i128) - (lines.top_px as i128));
        }
        if hold.allows_bottom_slack
            || matches!(hold.reason, HoldReason::Opening(_, OpeningKind::Saved))
            || hit.height_px() > lines.readable_px()
        {
            return w;
        }
        let old_bottom_shifted =
            clamp_i128((change.old.bottom_px as i128) + (change.viewport_delta() as i128) + (self.epsilon() as i128));
        let result =
            if change.bottom_delta() < 0 && screen_bottom > lines.bottom_px && screen_bottom <= old_bottom_shifted {
                out.lines_move_content = true;
                clamp_i128((hit.bottom_px() as i128) - (lines.bottom_px as i128))
            } else if change.viewport_delta() != 0 && !lines.is_fully_visible(screen_top, screen_bottom) {
                if screen_top < lines.top_px {
                    clamp_i128((hit.top_px() as i128) - (lines.top_px as i128))
                } else {
                    clamp_i128((hit.bottom_px() as i128) - (lines.bottom_px as i128))
                }
            } else {
                return w;
            };
        hold.anchor = self.rebase(hold.anchor, result);
        self.mode = Mode::Held(hold);
        result
    }

    pub(crate) fn insertion_index(&self, point: InsertPoint) -> usize {
        match point {
            InsertPoint::Start => 0,
            InsertPoint::End => self.geometry.count(),
            InsertPoint::Index(i) => {
                if i <= 0 {
                    0
                } else {
                    (i as usize).min(self.geometry.count())
                }
            }
            InsertPoint::After(key) => self.geometry.index(key).map_or(self.geometry.count(), |i| i + 1),
            InsertPoint::Before(key) => self.geometry.index(key).unwrap_or(0),
        }
    }

    pub(crate) fn apply_ops(
        &mut self,
        ops: &[RowOp],
        tracked: &mut TrackedPoints,
        base: Px,
        out: &mut DecisionBuilder,
    ) {
        for op in ops {
            match op {
                RowOp::Insert { rows, at } => {
                    if rows.is_empty() {
                        continue;
                    }
                    let index = self.insertion_index(*at);
                    let arrivals = &mut self.arrivals;
                    let added = self.geometry.insert_with(rows, index as isize, |row| {
                        if row.is_arrival {
                            arrivals.push(row.key);
                        }
                    });
                    if added == 0 {
                        continue;
                    }
                    let appended = index == self.geometry.count() - added;
                    if index == 0 && self.pages.older_requested {
                        self.pages.settle(PageDirection::Older);
                    }
                    if appended && !self.edges.contains_newest && self.pages.newer_requested {
                        self.pages.settle(PageDirection::Newer);
                    }
                }
                RowOp::Delete(keys) => {
                    let mut i = 0usize;
                    while i < keys.len() {
                        let Some(first) = self.geometry.hit(keys[i]) else {
                            i += 1;
                            continue;
                        };
                        let removed = self.delete_run(&first, keys.len() - i, tracked, base, out, |offset, key| {
                            keys[i + offset] == key
                        });
                        i += removed;
                    }
                    let single = if keys.len() == 1 { Some(keys[0]) } else { None };
                    self.remove_deleted_arrivals(single);
                }
                RowOp::Update { key, height_px, order, location, .. } => {
                    let Some((old, new)) = self.geometry.update(*key, *height_px, *order) else {
                        continue;
                    };
                    if order.is_some() && old == new {
                        continue;
                    }
                    let took_place =
                        *location == ChangeLocation::Start && (tracked.mode_handed_over || tracked.instant_handed_over);
                    Self::map_points(tracked, *key, |a| {
                        if took_place && a.point_px == 0 {
                            return;
                        }
                        if *location == ChangeLocation::Start {
                            let shift = clamp_i128((old as i128) - (new as i128) - (a.point_px as i128)).max(0);
                            a.distance_px = clamp_i128((a.distance_px as i128) + (shift as i128));
                        }
                        a.point_px = location.map(a.point_px, old, new);
                    });
                }
                RowOp::Rename { key, to } => {
                    if !self.geometry.rename(*key, *to) {
                        continue;
                    }
                    Self::map_points(tracked, *key, |a| a.key = *to);
                    self.rename_row_references(*key, *to, tracked, out);
                }
                RowOp::Regroup { members, into, location } => {
                    self.regroup(members, *into, *location, tracked, out);
                }
                RowOp::ReplaceWindow(rows) => {
                    self.replace_window(rows, tracked, base, out);
                }
                RowOp::SetFlags(key, flags) => {
                    self.geometry.set_flags(*key, *flags);
                }
                RowOp::Move { key, to, order } => {
                    let Some(hit) = self.geometry.remove(*key) else {
                        continue;
                    };
                    let index = self.insertion_index(*to);
                    let spec =
                        RowSpec::new(hit.key(), hit.height_px(), hit.flags(), order.unwrap_or(hit.order()), false);
                    self.geometry.insert(&[spec], index as isize);
                }
            }
        }
    }

    fn remove_deleted_arrivals(&mut self, single_deletion: Option<RowKey>) {
        if self.arrivals.is_empty() {
            return;
        }
        let geo = &self.geometry;
        self.arrivals.retain(|&key| match single_deletion {
            Some(del) => del != key,
            None => geo.contains(key),
        });
    }

    pub(crate) fn map_points(tracked: &mut TrackedPoints, key: RowKey, mut body: impl FnMut(&mut Anchor)) {
        tracked.map_anchors(|mut anchor| {
            if anchor.key == key {
                body(&mut anchor);
            }
            anchor
        });
    }

    pub(crate) fn handover(&self, anchor: Anchor, hit: &RowHit, survivor: (RowKey, Px), base: Px) -> Anchor {
        let top = clamp_i128((hit.top_px() as i128) - (base as i128));
        let lines = self.current_lines;
        let distance = if lines.top_px <= top && top <= lines.bottom_px {
            clamp_i128((top as i128) - (lines.y(anchor.line) as i128))
        } else {
            anchor.distance_px
        };
        Anchor::new(survivor.0, survivor.1, anchor.line, distance)
    }

    fn delete_run(
        &mut self,
        first: &RowHit,
        limit: usize,
        tracked: &mut TrackedPoints,
        base: Px,
        out: &mut DecisionBuilder,
        mut matches: impl FnMut(usize, RowKey) -> bool,
    ) -> usize {
        let mut count = 0usize;
        let prev_of_first = self.geometry.previous(first).map(|p| (p.key(), p.height_px()));
        let mut keys_and_next: Vec<(RowKey, Option<RowKey>)> = Vec::new();
        self.geometry.walk_keys(first, |key, next| {
            count += 1;
            keys_and_next.push((key, next));
            if count >= limit {
                return false;
            }
            match next {
                Some(n) => matches(count, n),
                None => false,
            }
        });
        for (key, next) in keys_and_next {
            self.track_deletion(key, first, next, prev_of_first, tracked, base, out);
        }
        if count == 1 {
            self.geometry.remove_single(first.key());
        } else {
            let start = first.index() as isize;
            self.geometry.remove_range(start..(start + count as isize));
        }
        count
    }

    fn track_deletion(
        &mut self,
        key: RowKey,
        hit: &RowHit,
        next: Option<RowKey>,
        prev_of_hit: Option<(RowKey, Px)>,
        tracked: &mut TrackedPoints,
        base: Px,
        out: &mut DecisionBuilder,
    ) {
        let survivor = match next {
            Some(n) => Some((n, 0)),
            None => prev_of_hit,
        };
        if let Some(a) = tracked.instant {
            if a.key == key {
                tracked.instant = survivor.map(|s| self.handover(a, hit, s, base));
                tracked.instant_handed_over = true;
            }
        }
        if let Some(a) = tracked.mode {
            if a.key == key {
                tracked.mode = survivor.map(|s| self.handover(a, hit, s, base));
                tracked.mode_handed_over = true;
            }
        }
        if tracked.viewport.is_some_and(|v| v.key == key) {
            tracked.viewport = None;
        }
        if tracked.navigation_key == Some(key) {
            tracked.navigation_key = survivor.map(|s| s.0);
            tracked.navigation_lost = true;
        }
        if tracked.pin_newest_key == Some(key) {
            tracked.pin_newest_key = None;
        }
        if self.highlight.live.is_some_and(|l| l.key == key) || !self.highlight.fading.is_empty() {
            self.highlight.deleted(key, &mut out.decision);
        }
    }

    fn rename_row_references(
        &mut self,
        key: RowKey,
        new_key: RowKey,
        tracked: &mut TrackedPoints,
        out: &mut DecisionBuilder,
    ) {
        if tracked.navigation_key == Some(key) {
            tracked.navigation_key = Some(new_key);
        }
        if tracked.pin_newest_key == Some(key) {
            tracked.pin_newest_key = Some(new_key);
        }
        if let Some(mut t) = self.tracking {
            if t.pinned_newest_key == Some(key) {
                t.pinned_newest_key = Some(new_key);
                self.tracking = Some(t);
            }
        }
        for arrival in &mut self.arrivals {
            if *arrival == key {
                *arrival = new_key;
            }
        }
        self.highlight.renamed(key, new_key, &mut out.decision);
    }

    fn regroup(
        &mut self,
        members: &[RowKey],
        spec: RowSpec,
        location: ChangeLocation,
        tracked: &mut TrackedPoints,
        out: &mut DecisionBuilder,
    ) {
        let mut hits: Vec<RowHit> = Vec::with_capacity(members.len());
        for &key in members {
            if let Some(hit) = self.geometry.hit(key) {
                hits.push(hit);
            }
        }
        let Some(&first) = hits.iter().min_by_key(|h| h.index()) else {
            return;
        };
        let run_height = hits.iter().fold(0i128, |acc, h| acc + h.height_px() as i128);
        let run_height_px = clamp_i128(run_height);
        tracked.map_anchors(|anchor| {
            let Some(hit) = hits.iter().find(|h| h.key() == anchor.key) else {
                return anchor;
            };
            let member_off = clamp_i128((hit.top_px() as i128) - (first.top_px() as i128));
            let point = location.map_into_regroup(member_off, anchor.point_px, run_height_px, spec.height_px());
            Anchor::new(spec.key, point, anchor.line, anchor.distance_px)
        });
        for hit in &hits {
            self.geometry.remove_single(hit.key());
        }
        self.geometry.insert(&[spec], first.index() as isize);
        for hit in &hits {
            if hit.key() != spec.key {
                self.rename_row_references(hit.key(), spec.key, tracked, out);
            }
        }
    }

    fn replace_window(&mut self, rows: &[RowSpec], tracked: &mut TrackedPoints, base: Px, out: &mut DecisionBuilder) {
        let instant_hit = tracked.instant.and_then(|a| self.geometry.hit(a.key));
        let mode_hit = tracked.mode.and_then(|a| self.geometry.hit(a.key));
        let navigation_order = tracked.navigation_key.and_then(|k| self.geometry.order(k));
        let highlighted =
            self.highlight.live.and_then(|r| if self.geometry.contains(r.key) { Some(r.key) } else { None });
        self.geometry.replace_all(rows);
        self.remove_deleted_arrivals(None);

        let survivor_for = |geo: &crate::row_geometry::RowGeometry, order: HistoryOrder| -> Option<(RowKey, Px)> {
            if rows.is_empty() {
                return None;
            }
            if geo.count() != rows.len() {
                if let Some(next) = geo.lower_bound(order) {
                    return Some((next.key(), 0));
                }
                return geo.last().map(|h| (h.key(), h.height_px()));
            }
            let mut low = 0usize;
            let mut high = rows.len();
            while low < high {
                let mid = low + (high - low) / 2;
                if rows[mid].order < order {
                    low = mid + 1;
                } else {
                    high = mid;
                }
            }
            if low < rows.len() {
                return Some((rows[low].key, 0));
            }
            let last = &rows[rows.len() - 1];
            Some((last.key, last.height_px()))
        };

        let carry = |engine: &PositionEngine,
                     anchor: Option<Anchor>,
                     hit: Option<RowHit>,
                     handed_over: &mut bool|
         -> Option<Anchor> {
            let (Some(mut a), Some(hit)) = (anchor, hit) else {
                return anchor;
            };
            if let Some(height) = engine.geometry.height_px(a.key) {
                if height != hit.height_px() {
                    a.point_px = ChangeLocation::Whole.map(a.point_px, hit.height_px(), height);
                }
                return Some(a);
            }
            *handed_over = true;
            survivor_for(&engine.geometry, hit.order()).map(|s| engine.handover(a, &hit, s, base))
        };

        let mut ih = tracked.instant_handed_over;
        tracked.instant = carry(self, tracked.instant, instant_hit, &mut ih);
        tracked.instant_handed_over = ih;
        let mut mh = tracked.mode_handed_over;
        tracked.mode = carry(self, tracked.mode, mode_hit, &mut mh);
        tracked.mode_handed_over = mh;
        tracked.viewport = None;
        if let Some(key) = tracked.navigation_key {
            if !self.geometry.contains(key) {
                tracked.navigation_key = navigation_order.and_then(|o| survivor_for(&self.geometry, o).map(|s| s.0));
                tracked.navigation_lost = true;
            }
        }
        if let Some(key) = tracked.pin_newest_key {
            if !self.geometry.contains(key) {
                tracked.pin_newest_key = None;
            }
        }
        if let Some(hkey) = highlighted {
            if !self.geometry.contains(hkey) {
                self.highlight.deleted(hkey, &mut out.decision);
            }
        }
        let fading_keys: Vec<RowKey> = self.highlight.fading.iter().map(|r| r.key).collect();
        let live_key = self.highlight.live.map(|l| l.key);
        for key in fading_keys {
            if !self.geometry.contains(key) && Some(key) != live_key {
                self.highlight.deleted(key, &mut out.decision);
            }
        }
    }

    pub(crate) fn write_back(&mut self, tracked: &TrackedPoints, out: &mut DecisionBuilder) {
        if self.geometry.count() == 0 {
            if matches!(self.mode, Mode::Held(_)) {
                out.release(HoldRelease::HeldRowDeleted);
            }
            self.mode = Mode::Empty;
            return;
        }
        match self.mode {
            Mode::Reading(_) => {
                if let Some(a) = tracked.mode {
                    self.mode = Mode::Reading(a);
                }
            }
            Mode::Held(mut hold) => {
                if tracked.mode_handed_over {
                    out.release(HoldRelease::HeldRowDeleted);
                    let fallback = tracked.mode.or_else(|| self.capture(self.offset));
                    self.mode = Mode::reading_or_empty(fallback);
                } else if let Some(a) = tracked.mode {
                    hold.anchor = a;
                    self.mode = Mode::Held(hold);
                }
            }
            Mode::Pinned(_) | Mode::Empty => {}
        }
        if let Some(mut t) = self.tracking {
            if t.pinned_newest_key != tracked.pin_newest_key {
                t.pinned_newest_key = tracked.pin_newest_key;
                self.tracking = Some(t);
            }
        }
    }

    pub(crate) fn follows_newest_edge(
        &self,
        t: &PositionTransaction,
        change: Option<LinesChange>,
        governing: Governing,
    ) -> bool {
        if !self.visible
            || change.is_some()
            || t.cause != TransactionCause::History
            || t.animation == TransactionAnimation::Instant
            || self.tracking.is_some()
            || self.navigation.is_some()
            || self.configuration.motion == MotionPolicy::Reduced
            || self.geometry.count() == 0
        {
            return false;
        }
        if governing == Governing::Pinned {
            self.is_pinned()
        } else {
            governing == Governing::Held && self.is_held_prompt()
        }
    }

    pub(crate) fn select_pin_follow(&self, tracked: &TrackedPoints, out: &mut DecisionBuilder) {
        let Motion::Animated(curve) = out.decision.motion else {
            return;
        };
        if !self.is_pinned() || self.tracking.is_some() || self.navigation.is_some() || self.arrivals.is_empty() {
            return;
        }
        let Some(anchor) = tracked.viewport else { return };
        let Some(solved) = self.solve(anchor) else { return };
        let Some(hit) = self.geometry.hit(anchor.key) else { return };
        let from = solved.max(self.oldest_edge_offset());
        let diff = clamp_i128((self.offset as i128) - (from as i128));
        if diff <= self.epsilon() || diff >= self.current_lines.viewport_px {
            return;
        }
        let sy = clamp_i128((hit.top_px() as i128) + (anchor.point_px as i128) - (from as i128));
        let held = ScreenAnchor::new(anchor.key, hit.index(), anchor.point_px, sy);
        out.decision.pin_follow = Some(PinFollow { from_offset_px: from, held, curve });
    }
}
