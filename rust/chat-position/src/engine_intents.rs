use crate::anchor::{Anchor, Line};
use crate::configuration::MotionPolicy;
use crate::decision::{
    AdapterRequest, DecisionAnchor, HoldRelease, NavigationCommand, NavigationEnd, NavigationEndReason,
    NavigationRetarget, NavigationStart, NavigationStyle, ToastKind, WindowTarget,
};
use crate::engine::{DecisionBuilder, PositionEngine};
use crate::engine_resolve::InstantPoint;
use crate::intent::{
    HighlightKind, Intent, IntentId, IntentKind, Jump, JumpPlacement, JumpTarget, Opening, OpeningPlacement,
};
use crate::mode::{Hold, HoldReason, Mode, OpeningKind};
use crate::navigation::{AwaitedPlacement, LandingMode, NavigationPhase, NavigationState, TrackedPoints};
use crate::placement::{FocusRect, PinTarget, Placement};
use crate::row_geometry::RowHit;
use crate::rows::RowKey;
use crate::snapshot::Snapshot;
use crate::timers::{TimerKind, TimerRequest};
use crate::transaction::TargetResolution;
use crate::units::{Px, clamp_i128, within_epsilon};

impl PositionEngine {
    pub(crate) fn apply_intents(
        &mut self,
        fresh: &[Intent],
        tracked: &mut TrackedPoints,
        s: Snapshot,
        base: Px,
        out: &mut DecisionBuilder,
    ) -> Px {
        if self.navigation.is_some_and(|n| n.is_gliding()) {
            out.freeze_anchor =
                if out.suspended { tracked.instant.or_else(|| self.capture(base)) } else { self.capture(self.offset) };
        } else if self.tracking.is_some() {
            out.freeze_anchor = tracked.instant.or_else(|| self.capture(base));
        }
        let Some((&last, earlier)) = fresh.split_last() else {
            return self.resolve_by_mode(out);
        };
        for &intent in earlier {
            self.apply_earlier_intent(intent, out);
        }
        let instant = self.instant_point(tracked);
        self.apply_final_intent(last, instant, tracked, s, base, out)
    }

    fn apply_earlier_intent(&mut self, intent: Intent, out: &mut DecisionBuilder) {
        match intent.kind {
            IntentKind::KeepInPlace(_) | IntentKind::Open(_) => return,
            IntentKind::OwnSend(key) => {
                out.decision.requests.push(AdapterRequest::Flight { key, allowed: self.is_pinned() });
                if self.is_pinned() {
                    return;
                }
            }
            IntentKind::Reselect => {
                if self.is_pinned() {
                    return;
                }
            }
            IntentKind::GoDown
            | IntentKind::ToNewest(_)
            | IntentKind::Jump(_)
            | IntentKind::ToOldest { .. }
            | IntentKind::Reveal { .. }
            | IntentKind::PromptHold { .. } => {}
        }
        self.supersede(out, true);
        out.decision.ended.push(NavigationEnd {
            id: intent.id,
            landed: false,
            reason: NavigationEndReason::Superseded,
        });
    }

    pub(crate) fn supersede(&mut self, out: &mut DecisionBuilder, releases_hold: bool) {
        if let Some(nav) = self.navigation.take() {
            out.decision.ended.push(NavigationEnd {
                id: nav.id,
                landed: false,
                reason: NavigationEndReason::Superseded,
            });
            self.highlight.drop_pending(nav.id);
            if nav.is_awaiting() {
                self.finish_window(nav, true, out);
            } else {
                out.superseded_glide = Some(nav.id);
                if let Some(frozen) = out.freeze_anchor {
                    self.mode = Mode::Reading(frozen);
                }
            }
        }
        if releases_hold && matches!(self.mode, Mode::Held(_)) {
            out.release(HoldRelease::NewerIntent);
        }
        if let Some(t) = self.tracking.take() {
            self.travel_direction = 0;
            if !(self.is_pinned() && !t.pin_released) {
                if let Some(frozen) = out.freeze_anchor {
                    if !matches!(self.mode, Mode::Held(_)) {
                        self.mode = Mode::Reading(frozen);
                    }
                }
            }
        }
    }

    fn continue_without_placement(
        &mut self,
        tracked: &TrackedPoints,
        s: Snapshot,
        base: Px,
        out: &mut DecisionBuilder,
    ) -> Px {
        if let (Some(resolution), Some(nav)) = (out.resolution, self.navigation) {
            if nav.is_awaiting() && nav.id == resolution.intent_id() {
                return self.start_after_window(resolution, tracked, s, base, out);
            }
        }
        if self.tracking.is_some() {
            let instant = self.instant_point(tracked);
            out.set_anchor(instant.anchor);
            return instant.offset_px;
        }
        let Some(nav) = self.navigation else {
            return self.resolve_by_mode(out);
        };
        if !nav.is_gliding() {
            return self.resolve_by_mode(out);
        }
        if out.suspended {
            return self.reaim(tracked, s, out);
        }
        out.set_anchor(DecisionAnchor::None);
        self.offset
    }

    fn report_missing_target(&self, id: IntentId, out: &mut DecisionBuilder) {
        out.decision.ended.push(NavigationEnd { id, landed: false, reason: NavigationEndReason::Missing });
        out.decision.requests.push(AdapterRequest::Toast(ToastKind::MessageNotFound));
    }

    fn apply_final_intent(
        &mut self,
        intent: Intent,
        instant: InstantPoint,
        tracked: &TrackedPoints,
        s: Snapshot,
        base: Px,
        out: &mut DecisionBuilder,
    ) -> Px {
        let id = intent.id;
        match intent.kind {
            IntentKind::Open(opening) => self.apply_open(opening, id, s, out),
            IntentKind::Jump(jump) => self.apply_jump(jump, id, instant, tracked, s, base, out),
            IntentKind::GoDown | IntentKind::Reselect => {
                if matches!(intent.kind, IntentKind::Reselect) && self.is_pinned() && self.navigation.is_none() {
                    return self.pin_offset(self.current_pin());
                }
                self.apply_to_newest(true, id, instant, s, base, out)
            }
            IntentKind::ToNewest(request) => self.apply_to_newest(request.animated, id, instant, s, base, out),
            IntentKind::ToOldest { animated } => {
                self.supersede(out, true);
                let landing = LandingMode::HeldStrict(HoldReason::Jump(id));
                if !self.edges.contains_oldest {
                    return self.await_window(
                        id,
                        WindowTarget::Oldest,
                        AwaitedPlacement::Edge { placement: Placement::OldestEdge, animated },
                        landing,
                        s,
                        out,
                    );
                }
                self.start_navigation(
                    id,
                    Placement::OldestEdge,
                    landing,
                    animated,
                    NavigationStyle::Auto,
                    instant,
                    s,
                    base,
                    out,
                )
            }
            IntentKind::KeepInPlace(key) => {
                if let Some(a) = tracked.instant {
                    if a.key == key
                        && matches!(self.mode, Mode::Reading(_))
                        && self.tracking.is_none()
                        && self.navigation.is_none()
                    {
                        if let Some(w) = self.solve(a) {
                            self.mode = Mode::Reading(a);
                            return w;
                        }
                    }
                }
                self.continue_without_placement(tracked, s, base, out)
            }
            IntentKind::Reveal { key, animated } => {
                if !self.geometry.contains(key) {
                    return self.continue_without_placement(tracked, s, base, out);
                }
                self.interrupt_for_input(s, out);
                if self.tracking.is_some() {
                    self.tracking = None;
                    self.travel_direction = 0;
                }
                if matches!(self.mode, Mode::Held(_)) {
                    out.release(HoldRelease::UserInput);
                }
                if let Some(captured) = self.capture(instant.offset_px) {
                    self.mode = Mode::Reading(captured);
                }
                self.start_navigation(
                    id,
                    Placement::MinimalVisible(key),
                    LandingMode::Reading,
                    animated,
                    NavigationStyle::Auto,
                    instant,
                    s,
                    base,
                    out,
                )
            }
            IntentKind::PromptHold { key, gap_px } => {
                let Some(hit) = self.geometry.hit(key) else {
                    return self.continue_without_placement(tracked, s, base, out);
                };
                self.supersede(out, true);
                self.update_prompt_slack(&hit, gap_px);
                let lifted = InstantPoint {
                    offset_px: instant.offset_px.min(self.newest_edge_offset()),
                    anchor: instant.anchor,
                };
                self.start_navigation(
                    id,
                    Placement::Top { key, gap_px },
                    LandingMode::Prompt(id),
                    true,
                    NavigationStyle::Auto,
                    lifted,
                    s,
                    base,
                    out,
                )
            }
            IntentKind::OwnSend(key) => {
                if self.is_pinned() && self.navigation.is_none() {
                    out.decision.requests.push(AdapterRequest::Flight { key, allowed: true });
                    if self.tracking.is_some() {
                        self.tracking = None;
                        self.travel_direction = 0;
                    }
                    return self.pin_offset(self.current_pin());
                }
                self.supersede(out, true);
                out.decision.requests.push(AdapterRequest::Flight { key, allowed: false });
                if !self.edges.contains_newest {
                    return self.await_window(
                        id,
                        WindowTarget::Newest,
                        AwaitedPlacement::Edge { placement: Placement::NewestEdge, animated: true },
                        LandingMode::Pinned,
                        s,
                        out,
                    );
                }
                self.start_navigation(
                    id,
                    Placement::NewestEdge,
                    LandingMode::Pinned,
                    true,
                    NavigationStyle::Auto,
                    instant,
                    s,
                    base,
                    out,
                )
            }
        }
    }

    fn apply_open(&mut self, opening: Opening, id: IntentId, s: Snapshot, out: &mut DecisionBuilder) -> Px {
        self.supersede(out, true);
        out.opening_frame_zero = true;
        let lines = self.current_lines;
        let mut highlight_key: Option<RowKey> = None;
        let w = match opening.placement {
            OpeningPlacement::Newest => {
                self.mode = Mode::Pinned(PinTarget::TUCKED);
                return self.pin_offset(PinTarget::TUCKED);
            }
            OpeningPlacement::Unread { divider } => {
                self.open_held_or_pinned(Placement::Top { key: divider, gap_px: 0 }, id, OpeningKind::Unread, true)
            }
            OpeningPlacement::Saved { key, distance_px, order } => {
                let target = if self.geometry.contains(key) {
                    Some(key)
                } else {
                    self.geometry.lower_bound(order).map(|h| h.key())
                };
                let (Some(found), Some(top)) = (target, target.and_then(|k| self.geometry.top_px(k))) else {
                    self.mode = Mode::Pinned(PinTarget::TUCKED);
                    return self.pin_offset(PinTarget::TUCKED);
                };
                let dist = if found == key { distance_px } else { 0 };
                let anchor = Anchor::new(found, 0, Line::Top, dist);
                let raw = clamp_i128((top as i128) - (lines.top_px as i128) - (anchor.distance_px as i128));
                if raw > self.newest_edge_offset() && self.edges.contains_newest {
                    self.mode = Mode::Pinned(PinTarget::TUCKED);
                    return self.pin_offset(PinTarget::TUCKED);
                }
                let w = self.clamp_to_range(raw);
                let rebased = self.rebase(anchor, w);
                self.mode = Mode::Held(Hold {
                    anchor: rebased,
                    reason: HoldReason::Opening(id, OpeningKind::Saved),
                    yields_at_newest_edge: true,
                    allows_bottom_slack: false,
                });
                w
            }
            OpeningPlacement::Focus(key, rect) => {
                let place = self.focus_placement(key, rect);
                let w = self.open_held_or_pinned(place, id, OpeningKind::Focus, false);
                if self.geometry.contains(key) {
                    highlight_key = Some(key);
                }
                w
            }
            OpeningPlacement::AnchorOnly(key) => {
                let height = self.geometry.height_px(key).unwrap_or(0);
                let place = if height <= lines.readable_px() {
                    Placement::Bottom { key, gap_px: 0 }
                } else {
                    Placement::Top { key, gap_px: 0 }
                };
                let w = self.open_held_or_pinned(place, id, OpeningKind::AnchorOnly, false);
                if self.geometry.contains(key) {
                    highlight_key = Some(key);
                }
                w
            }
            OpeningPlacement::Oldest => self.open_held_or_pinned(Placement::OldestEdge, id, OpeningKind::Oldest, false),
        };
        if let (Some(key), Some(request)) = (highlight_key, opening.highlight) {
            self.highlight.request(request, id, key, s.time, &mut out.decision);
            self.highlight.start_now(id, s.time, self.visible, &mut out.decision);
        }
        w
    }

    fn open_held_or_pinned(&mut self, placement: Placement, id: IntentId, kind: OpeningKind, yields: bool) -> Px {
        let Some(placed) = self.geometry.place(placement, self.placement_frame(self.offset, None)) else {
            self.mode = Mode::Pinned(PinTarget::TUCKED);
            return self.pin_offset(PinTarget::TUCKED);
        };
        if placed.clamp == Some(crate::placement::EdgeClamp::Newest) && yields && self.edges.contains_newest {
            self.mode = Mode::Pinned(PinTarget::TUCKED);
            return self.pin_offset(PinTarget::TUCKED);
        }
        if let Some(anchor) = placed.landing.or_else(|| self.capture(placed.offset_px)) {
            self.mode = Mode::Held(Hold {
                anchor,
                reason: HoldReason::Opening(id, kind),
                yields_at_newest_edge: yields,
                allows_bottom_slack: false,
            });
        }
        placed.offset_px
    }

    fn focus_placement(&self, key: RowKey, rect: Option<FocusRect>) -> Placement {
        if let Some(rect) = rect {
            if let Some(height) = self.geometry.height_px(key) {
                if height > self.current_lines.readable_px() {
                    return Placement::Rect(key, rect);
                }
            }
        }
        Placement::Center(key)
    }

    fn jump_placement(&self, jump: Jump, key: RowKey, rect: Option<FocusRect>) -> Placement {
        match jump.placement {
            JumpPlacement::Center => self.focus_placement(key, rect.or(jump.rect)),
            JumpPlacement::Top { gap_px } => Placement::Top { key, gap_px },
            JumpPlacement::MinimalVisible => Placement::MinimalVisible(key),
        }
    }

    fn apply_jump(
        &mut self,
        jump: Jump,
        id: IntentId,
        instant: InstantPoint,
        tracked: &TrackedPoints,
        s: Snapshot,
        base: Px,
        out: &mut DecisionBuilder,
    ) -> Px {
        match jump.target {
            JumpTarget::Unloaded(r) => {
                self.supersede(out, false);
                self.await_window(
                    id,
                    WindowTarget::Around(r),
                    AwaitedPlacement::Jump(jump),
                    LandingMode::HeldStrict(HoldReason::Jump(id)),
                    s,
                    out,
                )
            }
            JumpTarget::Loaded(key) => {
                let Some(hit) = self.geometry.hit(key) else {
                    self.report_missing_target(id, out);
                    return self.continue_without_placement(tracked, s, base, out);
                };
                self.supersede(out, true);
                if let Some(request) = jump.highlight {
                    self.highlight.request(request, id, key, s.time, &mut out.decision);
                }
                let presented =
                    clamp_i128((instant.offset_px as i128) + ((s.presented_offset_px as i128) - (base as i128)));
                let st = clamp_i128((hit.top_px() as i128) - (presented as i128));
                let sb = clamp_i128((hit.bottom_px() as i128) - (presented as i128));
                if jump.skips_when_fully_visible && self.current_lines.is_fully_visible(st, sb) {
                    let w = instant.offset_px;
                    let point = hit.height_px() / 2;
                    let dist = clamp_i128(
                        (hit.top_px() as i128) + (point as i128) - (w as i128) - (self.current_lines.mid_px() as i128),
                    );
                    self.mode = Mode::Held(Hold {
                        anchor: Anchor::new(key, point, Line::Mid, dist),
                        reason: HoldReason::Jump(id),
                        yields_at_newest_edge: false,
                        allows_bottom_slack: false,
                    });
                    out.decision.ended.push(NavigationEnd { id, landed: true, reason: NavigationEndReason::NoMotion });
                    self.highlight.start_now(id, s.time, self.visible, &mut out.decision);
                    return w;
                }
                let place = self.jump_placement(jump, key, None);
                self.start_navigation(
                    id,
                    place,
                    LandingMode::HeldStrict(HoldReason::Jump(id)),
                    jump.animated,
                    NavigationStyle::Auto,
                    instant,
                    s,
                    base,
                    out,
                )
            }
        }
    }

    fn apply_to_newest(
        &mut self,
        animated: bool,
        id: IntentId,
        instant: InstantPoint,
        s: Snapshot,
        base: Px,
        out: &mut DecisionBuilder,
    ) -> Px {
        self.supersede(out, true);
        if !self.edges.contains_newest {
            return self.await_window(
                id,
                WindowTarget::Newest,
                AwaitedPlacement::Edge { placement: Placement::NewestEdge, animated },
                LandingMode::Pinned,
                s,
                out,
            );
        }
        let presented = clamp_i128((instant.offset_px as i128) + ((s.presented_offset_px as i128) - (base as i128)));
        let (placement, landing) =
            if let Some(pin_row) = self.geometry.last_pin_target(self.configuration.anchor_scan_limit) {
                if pin_row.height_px() > self.current_lines.readable_px()
                    && clamp_i128((pin_row.top_px() as i128) - (presented as i128)) >= self.current_lines.bottom_px
                {
                    (Placement::Top { key: pin_row.key(), gap_px: 0 }, LandingMode::HeldStrict(HoldReason::Jump(id)))
                } else {
                    (Placement::NewestEdge, LandingMode::Pinned)
                }
            } else {
                (Placement::NewestEdge, LandingMode::Pinned)
            };
        self.start_navigation(id, placement, landing, animated, NavigationStyle::Auto, instant, s, base, out)
    }

    fn await_window(
        &mut self,
        id: IntentId,
        target: WindowTarget,
        placement: AwaitedPlacement,
        landing: LandingMode,
        s: Snapshot,
        out: &mut DecisionBuilder,
    ) -> Px {
        if let AwaitedPlacement::Jump(jump) = placement {
            if let Some(request) = jump.highlight {
                self.highlight.request(request, id, RowKey(i64::MIN), s.time, &mut out.decision);
            }
        }
        self.navigation = Some(NavigationState {
            id,
            placement: Placement::NewestEdge,
            phase: NavigationPhase::AwaitingWindow(placement),
            landing,
            target_lost: false,
            progress_shown: false,
        });
        out.decision.requests.push(AdapterRequest::LoadWindow { target, for_intent: id });
        out.decision
            .timers
            .push(TimerRequest::new(TimerKind::ShowProgress(id), s.time.adding(self.configuration.progress_delay)));
        self.resolve_by_mode(out)
    }

    fn landing_mode(&self, landing: LandingMode, anchor: Option<Anchor>, w: Px) -> Mode {
        let held_landing = |reason: HoldReason, allows_slack: bool| -> Mode {
            let Some(a) = anchor.or_else(|| self.capture(w)) else {
                return Mode::Empty;
            };
            Mode::Held(Hold {
                anchor: self.rebase(a, w),
                reason,
                yields_at_newest_edge: false,
                allows_bottom_slack: allows_slack,
            })
        };
        match landing {
            LandingMode::HeldStrict(reason) => held_landing(reason, false),
            LandingMode::Pinned => Mode::Pinned(PinTarget::TUCKED),
            LandingMode::Reading => Mode::reading_or_empty(self.capture(w)),
            LandingMode::Prompt(id) => held_landing(HoldReason::Prompt(id), true),
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn start_navigation(
        &mut self,
        id: IntentId,
        placement: Placement,
        landing: LandingMode,
        animated: bool,
        style: NavigationStyle,
        instant: InstantPoint,
        s: Snapshot,
        base: Px,
        out: &mut DecisionBuilder,
    ) -> Px {
        let presented = clamp_i128((instant.offset_px as i128) + ((s.presented_offset_px as i128) - (base as i128)));
        let Some(placed) = self.geometry.place(placement, self.placement_frame(presented, None)) else {
            out.decision.ended.push(NavigationEnd { id, landed: false, reason: NavigationEndReason::Missing });
            self.highlight.drop_pending(id);
            return instant.offset_px;
        };
        let target = placed.offset_px;
        let instantly = !animated || !self.visible || self.configuration.motion == MotionPolicy::Reduced;
        let glide_still_running = out.superseded_glide.is_some() && !out.suspended;
        let still = within_epsilon(target, presented, self.epsilon()) && !glide_still_running;
        if instantly || still {
            self.mode = self.landing_mode(landing, placed.landing, target);
            out.decision.ended.push(NavigationEnd {
                id,
                landed: true,
                reason: if still { NavigationEndReason::NoMotion } else { NavigationEndReason::Landed },
            });
            self.highlight.start_now(id, s.time, self.visible, &mut out.decision);
            if instantly && !still {
                out.instant_placement = true;
            }
            return target;
        }
        self.navigation = Some(NavigationState {
            id,
            placement,
            phase: NavigationPhase::Gliding,
            landing,
            target_lost: false,
            progress_shown: false,
        });
        if let Some(a) = self.capture(instant.offset_px) {
            self.mode = Mode::Reading(a);
        }
        out.decision.navigation = NavigationCommand::Start(NavigationStart {
            id,
            target_offset_px: target,
            style,
            curve: self.configuration.navigation_curve,
            toward_newest_edge: placement == Placement::NewestEdge,
        });
        out.set_anchor(instant.anchor);
        target
    }

    pub(crate) fn start_after_window(
        &mut self,
        resolution: TargetResolution,
        tracked: &TrackedPoints,
        s: Snapshot,
        base: Px,
        out: &mut DecisionBuilder,
    ) -> Px {
        let id = resolution.intent_id();
        let Some(nav) = self.navigation else {
            return self.resolve_by_mode(out);
        };
        let NavigationPhase::AwaitingWindow(awaited) = nav.phase else {
            return self.resolve_by_mode(out);
        };
        if nav.id != id {
            return self.resolve_by_mode(out);
        }
        self.finish_window(nav, false, out);
        self.navigation = None;
        let (found_key, found_rect, found_kind): (RowKey, Option<FocusRect>, Option<HighlightKind>) = match resolution {
            TargetResolution::Missing(_) => {
                self.report_missing_target(id, out);
                self.highlight.drop_pending(id);
                return self.resolve_by_mode(out);
            }
            TargetResolution::QuoteMissing(_, key) => {
                out.decision.requests.push(AdapterRequest::Toast(ToastKind::QuoteNotFound));
                (key, None, Some(HighlightKind::Message))
            }
            TargetResolution::Found(_, key, rect) => (key, rect, None),
        };
        let (placement, animated) = match awaited {
            AwaitedPlacement::Jump(jump) => {
                if !self.geometry.contains(found_key) {
                    self.report_missing_target(id, out);
                    self.highlight.drop_pending(id);
                    return self.resolve_by_mode(out);
                }
                let p = self.jump_placement(jump, found_key, found_rect);
                self.highlight.retarget(id, found_key, found_kind);
                (p, jump.animated)
            }
            AwaitedPlacement::Edge { placement, animated } => (placement, animated),
        };
        if matches!(self.mode, Mode::Held(_)) {
            out.release(HoldRelease::NewerIntent);
        }
        let survived = tracked.instant.is_some() && !tracked.instant_handed_over;
        let instant = if survived {
            self.instant_point(tracked)
        } else {
            InstantPoint { offset_px: self.clamp_to_range(self.offset), anchor: DecisionAnchor::None }
        };
        self.start_navigation(
            id,
            placement,
            nav.landing,
            animated,
            if survived { NavigationStyle::Auto } else { NavigationStyle::Carousel },
            instant,
            s,
            if survived { base } else { s.presented_offset_px },
            out,
        )
    }

    fn finish_window(&self, nav: NavigationState, cancel: bool, out: &mut DecisionBuilder) {
        if cancel {
            out.decision.requests.push(AdapterRequest::CancelWindow(nav.id));
        }
        if nav.progress_shown {
            out.decision.requests.push(AdapterRequest::Progress { id: nav.id, visible: false });
        }
        out.decision.cancelled_timers.push(TimerKind::ShowProgress(nav.id));
    }

    fn update_prompt_slack(&mut self, hit: &RowHit, gap: Px) {
        let clearance = self.geometry.top_clearance(hit, self.current_lines);
        let raw =
            clamp_i128((hit.top_px() as i128) - ((self.current_lines.top_px as i128) + (gap.max(clearance) as i128)));
        let natural = clamp_i128((self.geometry.total_px() as i128) - (self.current_lines.pin_line_px() as i128));
        self.slack = clamp_i128((raw as i128) - (natural as i128)).max(0);
    }

    pub(crate) fn reaim(&mut self, tracked: &TrackedPoints, s: Snapshot, out: &mut DecisionBuilder) -> Px {
        let Some(mut nav) = self.navigation else {
            return self.resolve_by_mode(out);
        };
        let instant = self.instant_point(tracked);
        if nav.placement.key().is_some() {
            let Some(key) = tracked.navigation_key else {
                out.decision.ended.push(NavigationEnd {
                    id: nav.id,
                    landed: false,
                    reason: NavigationEndReason::TargetDeleted,
                });
                out.decision.navigation = NavigationCommand::Cancel(nav.id);
                self.highlight.drop_pending(nav.id);
                self.navigation = None;
                self.mode = Mode::reading_or_empty(self.capture(instant.offset_px));
                out.set_anchor(instant.anchor);
                return instant.offset_px;
            };
            if tracked.navigation_lost {
                nav.target_lost = true;
                self.highlight.drop_pending(nav.id);
            }
            if Some(key) != nav.placement.key() {
                nav.placement = nav.placement.replacing_key(key);
            }
        }
        if matches!(nav.landing, LandingMode::Prompt(_)) {
            if let Placement::Top { key, gap_px } = nav.placement {
                if let Some(hit) = self.geometry.hit(key) {
                    self.update_prompt_slack(&hit, gap_px);
                }
            }
        }
        let target = self
            .geometry
            .place(nav.placement, self.placement_frame(instant.offset_px, None))
            .map_or(instant.offset_px, |p| p.offset_px);
        self.navigation = Some(nav);
        if !self.visible || self.configuration.motion == MotionPolicy::Reduced {
            return self.land_now(nav, target, s, out);
        }
        if let Some(a) = self.capture(instant.offset_px) {
            self.mode = Mode::Reading(a);
        }
        out.decision.navigation = NavigationCommand::Retarget(NavigationRetarget {
            id: nav.id,
            target_offset_px: target,
            minimum_remaining: self.configuration.resume_minimum,
            toward_newest_edge: nav.placement == Placement::NewestEdge,
        });
        out.set_anchor(instant.anchor);
        target
    }

    pub(crate) fn land_now(&mut self, nav: NavigationState, target: Px, s: Snapshot, out: &mut DecisionBuilder) -> Px {
        out.decision.navigation = NavigationCommand::Cancel(nav.id);
        let result = self.finish_glide(nav, target, false, s, out);
        out.instant_placement = self.visible;
        result
    }

    pub(crate) fn motion_ended(&mut self, id: IntentId, s: Snapshot, out: &mut DecisionBuilder) {
        let Some(nav) = self.navigation else { return };
        if nav.id != id || !nav.is_gliding() {
            return;
        }
        let target = self.offset;
        self.offset = self.finish_glide(nav, target, true, s, out);
    }

    fn finish_glide(
        &mut self,
        nav: NavigationState,
        target: Px,
        checks_offset: bool,
        s: Snapshot,
        out: &mut DecisionBuilder,
    ) -> Px {
        self.navigation = None;
        let placed = self.geometry.place(nav.placement, self.placement_frame(target, None));
        let landed = !nav.target_lost
            && placed.is_some_and(|p| !checks_offset || within_epsilon(target, p.offset_px, self.epsilon()));
        let end = NavigationEnd {
            id: nav.id,
            landed,
            reason: if landed { NavigationEndReason::Landed } else { NavigationEndReason::TargetDeleted },
        };
        out.decision.ended.push(end);
        let mut result = target;
        if landed {
            if let Some(placed) = placed {
                if checks_offset && matches!(nav.landing, LandingMode::Pinned) {
                    result = placed.offset_px;
                }
                self.mode = self.landing_mode(nav.landing, placed.landing, result);
            } else {
                self.mode = Mode::reading_or_empty(self.capture(target));
            }
        } else {
            self.mode = Mode::reading_or_empty(self.capture(target));
        }
        self.highlight.navigation_ended(end, 0, 0, s.time, self.visible, &mut out.decision);
        result
    }

    pub(crate) fn interrupt_for_input(&mut self, s: Snapshot, out: &mut DecisionBuilder) {
        let Some(nav) = self.navigation.take() else { return };
        let end = NavigationEnd { id: nav.id, landed: false, reason: NavigationEndReason::UserInput };
        out.decision.ended.push(end);
        if nav.is_gliding() {
            out.superseded_glide = Some(nav.id);
            let vis = self.visible_px(nav.placement.key(), s.presented_offset_px);
            let threshold = self.current_lines.scale.px(self.configuration.interrupted_visible_points);
            self.highlight.navigation_ended(end, vis, threshold, s.time, self.visible, &mut out.decision);
        } else {
            self.finish_window(nav, true, out);
            self.highlight.drop_pending(nav.id);
        }
    }
}
