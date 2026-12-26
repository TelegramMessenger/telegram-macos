use crate::decision::{AdapterRequest, HoldRelease};
use crate::engine::{DecisionBuilder, PositionEngine};
use crate::events::PositionEvent;
use crate::input::UserInputKind;
use crate::mode::Mode;
use crate::navigation::TrackingState;
use crate::placement::PinTarget;
use crate::snapshot::Snapshot;
use crate::timers::{TimerKind, TimerRequest};
use crate::units::{clamp_i128, within_epsilon};

impl PositionEngine {
    pub(crate) fn handle_event(&mut self, event: PositionEvent, s: Snapshot, out: &mut DecisionBuilder) {
        let offset_before = self.offset;
        let slack_before = self.slack;
        match event {
            PositionEvent::InputBegan(kind) => {
                if self.tracking.is_none() {
                    self.input_began(kind, s, out);
                } else if let Some(mut t) = self.tracking {
                    out.decision.cancelled_timers.push(TimerKind::InputIdle(t.serial));
                    self.input_serial = self.input_serial.saturating_add(1);
                    t.serial = self.input_serial;
                    t.kind = kind;
                    self.tracking = Some(t);
                }
                self.frame_during_input(s);
            }
            PositionEvent::InputStep { kind, settle_after } => {
                if self.tracking.is_none() {
                    self.input_began(kind, s, out);
                }
                if let Some(t) = self.tracking {
                    out.decision
                        .timers
                        .push(TimerRequest::new(TimerKind::InputIdle(t.serial), s.time.adding(settle_after)));
                }
                self.frame_during_input(s);
            }
            PositionEvent::InputEnded(_) => {
                if self.tracking.is_some() {
                    self.input_ended(s, out);
                }
            }
            PositionEvent::Frame => {
                if self.tracking.is_some() {
                    self.frame_during_input(s);
                }
            }
            PositionEvent::NavigationMotionEnded(id) => {
                self.motion_ended(id, s, out);
            }
            PositionEvent::Timer(request) => {
                self.timer_fired(request, s, out);
            }
            PositionEvent::Visibility(is_visible) => {
                self.visible = is_visible;
                if is_visible {
                    self.highlight.became_visible(s.time, &mut out.decision);
                } else if let Some(nav) = self.navigation {
                    if nav.is_gliding() {
                        let target = self.offset;
                        self.offset = self.land_now(nav, target, s, out);
                        out.instant_placement = false;
                    }
                }
            }
            PositionEvent::PageFailed(direction) => {
                self.pages.settle(direction);
            }
            PositionEvent::MotionPolicy(policy) => {
                self.configuration.motion = policy;
            }
        }
        if self.tracking.is_none() && !self.navigation.is_some_and(|n| n.is_gliding()) {
            let w = self.offset;
            self.offset = self.clamp_and_transition(w, out);
            if self.is_pinned() && !self.edges.contains_newest {
                self.mode = Mode::reading_or_empty(self.capture(self.offset));
            }
        }
        self.update_slack();
        if !out.anchor_set {
            out.set_anchor(self.declared_mode_anchor());
        }
        self.select_motion(None, None, offset_before, out);
        out.decision.changes_geometry = self.offset != offset_before || self.slack != slack_before;
    }

    fn input_began(&mut self, kind: UserInputKind, s: Snapshot, out: &mut DecisionBuilder) {
        self.input_serial = self.input_serial.saturating_add(1);
        self.offset = s.model_offset_px;
        if self.navigation.is_some() {
            self.interrupt_for_input(s, out);
        }
        let pin_row =
            if self.is_pinned() { self.geometry.last_pin_target(self.configuration.anchor_scan_limit) } else { None };
        self.tracking = Some(TrackingState {
            kind,
            serial: self.input_serial,
            pinned_newest_key: pin_row.map(|r| r.key()),
            pin_released: false,
        });
        self.travel_direction = 0;
        self.last_presented_offset = s.presented_offset_px;
        if matches!(self.mode, Mode::Held(_)) {
            out.release(HoldRelease::UserInput);
            self.mode = Mode::reading_or_empty(self.presented_top_anchor(s, self.offset));
        } else if matches!(self.mode, Mode::Reading(_)) {
            if let Some(a) = self.capture(self.offset) {
                self.mode = Mode::Reading(a);
            }
        }
    }

    fn frame_during_input(&mut self, s: Snapshot) {
        if s.presented_offset_px != self.last_presented_offset {
            self.travel_direction = if s.presented_offset_px > self.last_presented_offset { 1 } else { -1 };
        }
        self.offset = s.model_offset_px;
        if self.is_pinned() {
            if let Some(mut t) = self.tracking {
                if !t.pin_released {
                    let bottom = t
                        .pinned_newest_key
                        .and_then(|k| self.geometry.hit(k).map(|h| h.bottom_px()))
                        .unwrap_or_else(|| clamp_i128((self.geometry.total_px() as i128) + (self.slack as i128)));
                    let threshold = clamp_i128(
                        (bottom as i128) - (self.current_lines.pin_line_px() as i128) - (self.epsilon() as i128),
                    );
                    if self.offset < threshold {
                        t.pin_released = true;
                        self.tracking = Some(t);
                        self.mode = Mode::reading_or_empty(self.capture(self.offset));
                    }
                }
            }
        }
        if self.slack > 0 && !self.is_held_prompt() {
            self.shrink_slack();
        }
    }

    fn input_ended(&mut self, s: Snapshot, out: &mut DecisionBuilder) {
        self.offset = s.model_offset_px;
        let still_pinned = self.is_pinned() && !self.tracking.map_or(true, |t| t.pin_released);
        self.tracking = None;
        self.travel_direction = 0;
        if !self.is_held_prompt() {
            self.shrink_slack();
        }
        if still_pinned {
            let target = self.pin_offset(PinTarget::TUCKED);
            if !within_epsilon(self.offset, target, self.epsilon()) {
                self.offset = target;
                out.settle = true;
            }
            self.mode = Mode::Pinned(PinTarget::TUCKED);
            return;
        }
        self.offset = self.clamp_to_range(self.offset);
        self.mode = self.resting_mode(self.offset);
    }

    fn timer_fired(&mut self, request: TimerRequest, s: Snapshot, out: &mut DecisionBuilder) {
        match request.kind {
            TimerKind::HighlightEnd(_) | TimerKind::HighlightFadeEnd(_) => {
                self.highlight.timer_fired(request.kind, &mut out.decision);
            }
            TimerKind::ShowProgress(id) => {
                let Some(mut nav) = self.navigation else { return };
                if nav.id != id || !nav.is_awaiting() || nav.progress_shown {
                    return;
                }
                nav.progress_shown = true;
                self.navigation = Some(nav);
                out.decision.requests.push(AdapterRequest::Progress { id, visible: true });
            }
            TimerKind::InputIdle(serial) => {
                let Some(t) = self.tracking else { return };
                if t.serial != serial {
                    return;
                }
                self.input_ended(s, out);
            }
        }
    }
}
