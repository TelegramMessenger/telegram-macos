use crate::anchor::{Anchor, Line, ScreenAnchor};
use crate::configuration::MotionPolicy;
use crate::decision::{DecisionAnchor, HoldRelease, InstantReason, Motion};
use crate::engine::{DecisionBuilder, PositionEngine};
use crate::intent::{Intent, IntentId, IntentKind, JumpTarget};
use crate::mode::{Hold, Mode};
use crate::navigation::TrackedPoints;
use crate::placement::{PinTarget, PlacementFrame};
use crate::rows::RowKey;
use crate::snapshot::Snapshot;
use crate::transaction::{MotionCurve, PositionTransaction, TargetResolution, TransactionAnimation, TransactionCause};
use crate::units::{Lines, Px, clamp_i128, within_epsilon};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Governing {
    First,
    Intent,
    WindowArrived(IntentId),
    Navigation,
    Tracking,
    Held,
    Pinned,
    Reading,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum InstantSource {
    None,
    PresentedTop,
    ModeAnchor,
    Edge,
    Key(RowKey),
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct InstantPoint {
    pub(crate) offset_px: Px,
    pub(crate) anchor: DecisionAnchor,
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct LinesChange {
    pub(crate) old: Lines,
    pub(crate) new: Lines,
    pub(crate) curve: Option<MotionCurve>,
    pub(crate) scale_changed: bool,
}

impl LinesChange {
    #[inline]
    pub(crate) const fn viewport_delta(&self) -> Px {
        clamp_i128((self.new.viewport_px as i128) - (self.old.viewport_px as i128))
    }

    #[inline]
    pub(crate) const fn top_delta(&self) -> Px {
        clamp_i128((self.new.top_px as i128) - (self.old.top_px as i128))
    }

    #[inline]
    pub(crate) const fn bottom_delta(&self) -> Px {
        clamp_i128((self.new.bottom_px as i128) - (self.old.bottom_px as i128) - (self.viewport_delta() as i128))
    }

    #[inline]
    pub(crate) const fn pin_delta(&self) -> Px {
        clamp_i128(
            (self.new.pin_line_px() as i128) - (self.old.pin_line_px() as i128) - (self.viewport_delta() as i128),
        )
    }
}

impl PositionEngine {
    #[inline]
    pub(crate) const fn epsilon(&self) -> Px {
        self.current_lines.epsilon_px()
    }

    #[inline]
    pub(crate) fn newest_edge_offset(&self) -> Px {
        clamp_i128(
            (self.geometry.total_px() as i128) + (self.slack as i128) - (self.current_lines.pin_line_px() as i128),
        )
    }

    #[inline]
    pub(crate) fn oldest_edge_offset(&self) -> Px {
        clamp_i128(-(self.current_lines.top_px as i128)).min(self.newest_edge_offset())
    }

    #[inline]
    pub(crate) fn clamp_to_range(&self, w: Px) -> Px {
        w.max(self.oldest_edge_offset()).min(self.newest_edge_offset())
    }

    #[inline]
    pub(crate) const fn current_pin(&self) -> PinTarget {
        match self.mode {
            Mode::Pinned(pin) => pin,
            _ => PinTarget::TUCKED,
        }
    }

    #[inline]
    pub(crate) const fn is_pinned(&self) -> bool {
        matches!(self.mode, Mode::Pinned(_))
    }

    #[inline]
    pub(crate) const fn is_held(&self) -> bool {
        matches!(self.mode, Mode::Held(_))
    }

    #[inline]
    pub(crate) const fn is_held_prompt(&self) -> bool {
        matches!(self.mode, Mode::Held(hold) if hold.allows_bottom_slack)
    }

    #[inline]
    pub(crate) const fn mode_anchor(&self) -> Option<Anchor> {
        match self.mode {
            Mode::Held(hold) => Some(hold.anchor),
            Mode::Reading(anchor) => Some(anchor),
            Mode::Empty | Mode::Pinned(_) => None,
        }
    }

    #[inline]
    pub(crate) const fn placement_frame(&self, offset: Px, pin: Option<PinTarget>) -> PlacementFrame {
        PlacementFrame {
            lines: self.current_lines,
            offset_px: offset,
            bottom_slack_px: self.slack,
            pin: match pin {
                Some(p) => p,
                None => self.current_pin(),
            },
            scan_limit: self.configuration.anchor_scan_limit,
        }
    }

    #[inline]
    pub(crate) fn pin_offset(&self, pin: PinTarget) -> Px {
        self.geometry.pin_offset(self.placement_frame(self.offset, Some(pin)))
    }

    #[inline]
    pub(crate) fn solve(&self, anchor: Anchor) -> Option<Px> {
        self.geometry.solve(anchor, self.current_lines)
    }

    #[inline]
    pub(crate) fn rebase(&self, anchor: Anchor, w: Px) -> Anchor {
        self.geometry.rebase(anchor, w, self.current_lines)
    }

    pub(crate) fn capture(&self, w: Px) -> Option<Anchor> {
        let line = clamp_i128((w as i128) + (self.current_lines.top_px as i128));
        if let Some(hit) = self.geometry.first_reading_anchor(line, self.configuration.anchor_scan_limit) {
            let line_plus_eps = clamp_i128((line as i128) + (self.epsilon() as i128));
            if hit.top_px() <= line && hit.bottom_px() > line_plus_eps {
                let pt = clamp_i128((line as i128) - (hit.top_px() as i128));
                return Some(Anchor::new(hit.key(), pt, Line::Top, 0));
            }
            let dist = clamp_i128((hit.top_px() as i128) - (line as i128));
            return Some(Anchor::new(hit.key(), 0, Line::Top, dist));
        }
        let any = (if line >= 0 { self.geometry.row_at(line) } else { self.geometry.first() })
            .or_else(|| self.geometry.last())?;
        let dist = clamp_i128((any.top_px() as i128) - (line as i128));
        Some(Anchor::new(any.key(), 0, Line::Top, dist))
    }

    pub(crate) fn anchor_at_key(&self, key: RowKey, base: Px) -> Option<Anchor> {
        let top = self.geometry.top_px(key)?;
        let dist = clamp_i128((top as i128) - (base as i128) - (self.current_lines.top_px as i128));
        Some(Anchor::new(key, 0, Line::Top, dist))
    }

    pub(crate) fn presented_top_anchor(&self, s: Snapshot, base: Px) -> Option<Anchor> {
        if let Some(top) = s.top {
            if let Some(row_top) = self.geometry.top_px(top.key) {
                let dist = clamp_i128(
                    (row_top as i128) + (top.point_px as i128) - (base as i128) - (self.current_lines.top_px as i128),
                );
                return Some(Anchor::new(top.key, top.point_px, Line::Top, dist));
            }
        }
        self.capture(base)
    }

    pub(crate) fn screen_anchor(&self, anchor: Anchor, w: Px) -> DecisionAnchor {
        let Some(hit) = self.geometry.hit(anchor.key) else {
            return DecisionAnchor::None;
        };
        let sy = clamp_i128((hit.top_px() as i128) + (anchor.point_px as i128) - (w as i128));
        DecisionAnchor::Point(ScreenAnchor::new(anchor.key, hit.index(), anchor.point_px, sy))
    }

    pub(crate) fn declared_mode_anchor(&self) -> DecisionAnchor {
        if self.tracking.is_some() || self.navigation.is_some_and(|n| n.is_gliding()) {
            return DecisionAnchor::None;
        }
        if let Mode::Pinned(pin) = self.mode {
            return DecisionAnchor::Edge(pin);
        }
        self.mode_anchor().map_or(DecisionAnchor::None, |a| self.screen_anchor(a, self.offset))
    }

    pub(crate) fn governing_plan(
        &self,
        fresh: &[Intent],
        resolution: Option<TargetResolution>,
    ) -> (Governing, InstantSource) {
        if self.geometry.count() == 0 && fresh.is_empty() {
            return (Governing::First, InstantSource::None);
        }
        let gliding = self.navigation.is_some_and(|n| n.is_gliding());
        let moving = self.tracking.is_some() || gliding;
        if let Some(&last) = fresh.last() {
            if matches!(last.kind, IntentKind::KeepInPlace(_)) && gliding && fresh.len() == 1 {
                return (Governing::Navigation, InstantSource::PresentedTop);
            }
            return (Governing::Intent, self.instant_source(last, moving));
        }
        if let Some(res) = resolution {
            return (Governing::WindowArrived(res.intent_id()), InstantSource::PresentedTop);
        }
        if gliding {
            return (Governing::Navigation, InstantSource::PresentedTop);
        }
        if self.tracking.is_some() {
            return (Governing::Tracking, InstantSource::PresentedTop);
        }
        match self.mode {
            Mode::Held(_) => (Governing::Held, InstantSource::ModeAnchor),
            Mode::Pinned(_) => (Governing::Pinned, InstantSource::Edge),
            Mode::Reading(_) => (Governing::Reading, InstantSource::ModeAnchor),
            Mode::Empty => (Governing::First, InstantSource::None),
        }
    }

    fn instant_source(&self, intent: Intent, moving: bool) -> InstantSource {
        let mode_source = if moving {
            InstantSource::PresentedTop
        } else if self.is_pinned() {
            InstantSource::Edge
        } else {
            InstantSource::ModeAnchor
        };
        match intent.kind {
            IntentKind::Open(_) => InstantSource::None,
            IntentKind::Jump(jump) => {
                if matches!(jump.target, JumpTarget::Unloaded(_)) {
                    mode_source
                } else {
                    InstantSource::PresentedTop
                }
            }
            IntentKind::GoDown
            | IntentKind::ToNewest(_)
            | IntentKind::ToOldest { .. }
            | IntentKind::Reveal { .. }
            | IntentKind::Reselect
            | IntentKind::OwnSend(_) => {
                if moving || !self.is_pinned() {
                    InstantSource::PresentedTop
                } else {
                    InstantSource::Edge
                }
            }
            IntentKind::PromptHold { .. } => mode_source,
            IntentKind::KeepInPlace(key) => {
                if !moving && matches!(self.mode, Mode::Reading(_)) {
                    if let (Some(top), Some(height)) = (self.geometry.top_px(key), self.geometry.height_px(key)) {
                        let st = clamp_i128((top as i128) - (self.offset as i128));
                        let sb = clamp_i128((top as i128) + (height as i128) - (self.offset as i128));
                        if self.current_lines.is_visible(st, sb) {
                            return InstantSource::Key(key);
                        }
                    }
                }
                mode_source
            }
        }
    }

    pub(crate) fn make_tracked(&self, source: InstantSource, s: Snapshot, base: Px) -> TrackedPoints {
        let mut tracked = TrackedPoints::new(source, self.mode_anchor());
        if let Some(nav) = self.navigation {
            if nav.is_gliding() {
                tracked.navigation_key = nav.placement.key();
            }
        }
        tracked.pin_newest_key = self.tracking.and_then(|t| t.pinned_newest_key);
        match source {
            InstantSource::PresentedTop => {
                tracked.instant = self.presented_top_anchor(s, base);
            }
            InstantSource::Key(key) => {
                tracked.instant = self.anchor_at_key(key, base);
            }
            InstantSource::ModeAnchor | InstantSource::Edge | InstantSource::None => {}
        }
        tracked
    }

    pub(crate) fn instant_point(&self, tracked: &TrackedPoints) -> InstantPoint {
        let uses_mode = tracked.instant_source == InstantSource::ModeAnchor;
        let point = |anchor: Option<Anchor>| -> Option<InstantPoint> {
            let anchor = anchor?;
            let w = self.solve(anchor)?;
            Some(InstantPoint { offset_px: w, anchor: self.screen_anchor(anchor, w) })
        };
        if let Some(p) = point(tracked.instant).or_else(|| if uses_mode { point(tracked.mode) } else { None }) {
            return p;
        }
        if tracked.instant_source == InstantSource::Edge || (uses_mode && self.is_pinned()) {
            let pin = self.current_pin();
            return InstantPoint { offset_px: self.pin_offset(pin), anchor: DecisionAnchor::Edge(pin) };
        }
        InstantPoint { offset_px: self.clamp_to_range(self.offset), anchor: DecisionAnchor::None }
    }

    pub(crate) fn resolve_by_mode(&mut self, out: &mut DecisionBuilder) -> Px {
        match self.mode {
            Mode::Held(hold) => {
                if hold.allows_bottom_slack {
                    return self.solve_held_prompt(hold, out);
                }
                self.solve(hold.anchor).unwrap_or(self.offset)
            }
            Mode::Pinned(pin) => self.pin_offset(pin),
            Mode::Reading(anchor) => self.solve(anchor).unwrap_or(self.offset),
            Mode::Empty => self.resolve_first(out),
        }
    }

    pub(crate) fn resolve_first(&mut self, out: &mut DecisionBuilder) -> Px {
        out.opening_frame_zero = true;
        let Some(first) = self.geometry.first() else {
            self.mode = Mode::Empty;
            return self.newest_edge_offset();
        };
        if self.edges.contains_newest {
            self.mode = Mode::Pinned(PinTarget::TUCKED);
            return self.pin_offset(PinTarget::TUCKED);
        }
        let anchor = Anchor::new(first.key(), 0, Line::Top, 0);
        self.mode = Mode::Reading(anchor);
        self.solve(anchor).unwrap_or(0)
    }

    pub(crate) fn clamp_and_transition(&mut self, w: Px, out: &mut DecisionBuilder) -> Px {
        let high = self.newest_edge_offset();
        let low = self.oldest_edge_offset();
        if w > high {
            if self.edges.contains_newest {
                match self.mode {
                    Mode::Held(mut hold) if !hold.yields_at_newest_edge => {
                        hold.anchor = self.rebase(hold.anchor, high);
                        self.mode = Mode::Held(hold);
                    }
                    Mode::Held(_) | Mode::Reading(_) => {
                        if self.is_held() {
                            out.release(HoldRelease::YieldAtNewestEdge);
                        }
                        self.mode = Mode::Pinned(PinTarget::TUCKED);
                        return self.pin_offset(PinTarget::TUCKED);
                    }
                    Mode::Pinned(_) | Mode::Empty => {}
                }
            } else {
                self.rebase_mode_anchor(high);
                self.require_newer_page = true;
            }
            return high;
        }
        if w < low {
            self.rebase_mode_anchor(low);
            if !self.edges.contains_oldest {
                self.require_older_page = true;
            }
            return low;
        }
        w
    }

    pub(crate) fn rebase_mode_anchor(&mut self, w: Px) {
        let lines = self.current_lines;
        let geo = &self.geometry;
        self.mode = self.mode.mapping_anchor(|a| geo.rebase(a, w, lines));
    }

    pub(crate) fn resting_mode(&self, w: Px) -> Mode {
        let tucked = self.pin_offset(PinTarget::TUCKED);
        let tucked_minus_eps = clamp_i128((tucked as i128) - (self.epsilon() as i128));
        if self.edges.contains_newest && self.geometry.count() > 0 && w >= tucked_minus_eps {
            let trailing = self
                .geometry
                .last_pin_target(self.configuration.anchor_scan_limit)
                .map_or(0, |h| clamp_i128((self.geometry.total_px() as i128) - (h.bottom_px() as i128)));
            let revealed = clamp_i128((w as i128) - (tucked as i128)).max(0);
            let trailing_plus_eps = clamp_i128((trailing as i128) + (self.epsilon() as i128));
            if revealed <= trailing_plus_eps {
                return Mode::Pinned(PinTarget::new(revealed.min(trailing)));
            }
        }
        Mode::reading_or_empty(self.capture(w))
    }

    pub(crate) fn solve_held_prompt(&mut self, hold: Hold, out: &mut DecisionBuilder) -> Px {
        let Some(w) = self.solve(hold.anchor) else {
            return self.offset;
        };
        let natural = clamp_i128((self.geometry.total_px() as i128) - (self.current_lines.pin_line_px() as i128));
        let needed = clamp_i128((w as i128) - (natural as i128));
        if needed > self.epsilon() {
            self.slack = needed;
            return w;
        }
        let neg_eps = clamp_i128(-(self.epsilon() as i128));
        if self.slack > 0 || needed >= neg_eps {
            self.slack = 0;
            out.release(HoldRelease::PromptSlackExhausted);
            self.mode = Mode::Pinned(PinTarget::TUCKED);
            return self.pin_offset(PinTarget::TUCKED);
        }
        self.slack = 0;
        w
    }

    pub(crate) fn update_slack(&mut self) {
        if self.slack <= 0 {
            return;
        }
        if self.is_held_prompt() {
            return;
        }
        if let Some(nav) = self.navigation {
            if nav.is_gliding() && matches!(nav.landing, crate::navigation::LandingMode::Prompt(_)) {
                return;
            }
        }
        self.shrink_slack();
        if self.slack == 0
            && self.tracking.is_none()
            && self.navigation.is_none()
            && matches!(self.mode, Mode::Reading(_))
            && self.edges.contains_newest
            && within_epsilon(self.offset, self.pin_offset(PinTarget::TUCKED), self.epsilon())
        {
            self.mode = Mode::Pinned(PinTarget::TUCKED);
        }
    }

    pub(crate) fn shrink_slack(&mut self) {
        let natural = clamp_i128((self.geometry.total_px() as i128) - (self.current_lines.pin_line_px() as i128));
        let needed = clamp_i128((self.offset as i128) - (natural as i128)).max(0);
        self.slack = self.slack.min(needed);
    }

    pub(crate) fn select_motion(
        &self,
        t: Option<&PositionTransaction>,
        change: Option<LinesChange>,
        offset_before: Px,
        out: &mut DecisionBuilder,
    ) {
        let mut instant = |reason: Option<InstantReason>| {
            out.decision.motion = Motion::Instant;
            out.decision.instant_reason = reason;
        };
        if !self.visible {
            instant(Some(InstantReason::Hidden));
            return;
        }
        if out.opening_frame_zero {
            instant(Some(InstantReason::OpeningFrameZero));
            return;
        }
        if out.instant_placement {
            instant(Some(if self.configuration.motion == MotionPolicy::Reduced {
                InstantReason::ReducedMotion
            } else {
                InstantReason::InstantPlacement
            }));
            return;
        }
        if let Some(t) = t {
            if t.cause == TransactionCause::Width || t.cause == TransactionCause::Theme {
                instant(Some(InstantReason::Reflow));
                return;
            }
            if let Some(change) = change {
                if change.scale_changed {
                    instant(Some(InstantReason::Scale));
                    return;
                }
                if change.viewport_delta() != 0 {
                    instant(Some(InstantReason::ViewportHeight));
                    return;
                }
            }
            if t.animation == TransactionAnimation::Instant {
                instant(Some(if t.cause == TransactionCause::Opening {
                    InstantReason::OpeningFrameZero
                } else {
                    InstantReason::Reflow
                }));
                return;
            }
        } else if !out.settle && offset_before == self.offset && !out.lines_move_content {
            instant(None);
            return;
        }
        let curve = if out.settle {
            self.configuration.settle_curve
        } else if out.lines_move_content {
            change.and_then(|c| c.curve).unwrap_or(self.configuration.row_curve)
        } else if let Some(t) = t {
            match t.animation {
                TransactionAnimation::Curve(c) => c,
                TransactionAnimation::Structural | TransactionAnimation::Instant => self.configuration.row_curve,
            }
        } else {
            self.configuration.row_curve
        };
        if self.configuration.motion == MotionPolicy::Reduced {
            instant(Some(InstantReason::ReducedMotion));
            return;
        }
        out.decision.motion = Motion::Animated(curve);
    }

    pub(crate) fn tail(&mut self, out: &mut DecisionBuilder, s: Snapshot, transaction: bool) {
        if !self.arrivals.is_empty() {
            self.arrivals.clear();
        }
        self.evaluate_pages(s, transaction, out);
        self.last_presented_offset = if self.tracking.is_some() { s.presented_offset_px } else { self.offset };
    }

    pub(crate) fn evaluate_pages(&mut self, s: Snapshot, transaction: bool, out: &mut DecisionBuilder) {
        let w;
        let mut travel = 0i32;
        if self.tracking.is_some() {
            w = if transaction { self.offset } else { s.presented_offset_px };
            travel = self.travel_direction;
        } else if self.navigation.is_some_and(|n| n.is_gliding()) && !transaction {
            w = s.presented_offset_px;
            travel = if self.offset > s.presented_offset_px {
                1
            } else if self.offset < s.presented_offset_px {
                -1
            } else {
                0
            };
        } else {
            w = self.offset;
        }
        let ahead =
            clamp_i128((self.configuration.page_ahead_viewports as i128) * (self.current_lines.viewport_px as i128));
        let above = w;
        let below =
            clamp_i128((self.geometry.total_px() as i128) - ((w as i128) + (self.current_lines.viewport_px as i128)));
        self.pages.evaluate(
            above,
            below,
            ahead,
            travel,
            self.edges,
            self.require_older_page,
            self.require_newer_page,
            &mut out.decision.requests,
        );
        self.require_older_page = false;
        self.require_newer_page = false;
    }

    pub(crate) fn visible_px(&self, key: Option<RowKey>, presented_offset: Px) -> Px {
        let Some(key) = key else { return 0 };
        let Some(hit) = self.geometry.hit(key) else { return 0 };
        let st = clamp_i128((hit.top_px() as i128) - (presented_offset as i128));
        let sb = clamp_i128((hit.bottom_px() as i128) - (presented_offset as i128));
        self.current_lines.visible_px(st, sb)
    }
}
