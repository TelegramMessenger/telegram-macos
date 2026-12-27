#![forbid(unsafe_code)]

mod motion;

pub use motion::{Glide, OMEGA_COLLAPSE, OMEGA_REVEAL, SPAN, Spring};
use motion::{larger, smaller};
use std::cmp::Ordering;
use std::collections::VecDeque;

const TOP_TOLERANCE: f64 = 0.5;
const FLICK_VELOCITY: f64 = 350.0;
const VELOCITY_WINDOW: f64 = 0.08;
const SCROLLED_AWAY: f64 = 4.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    None,
    MayBegin,
    Began,
    Changed,
    Stationary,
    Ended,
    Cancelled,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Momentum {
    None,
    Began,
    Changed,
    Ended,
}

#[derive(Clone, Copy, Debug)]
pub struct Input {
    pub phase: Phase,
    pub momentum: Momentum,
    pub delta_x: f64,
    pub delta_y: f64,
    pub precise: bool,
    pub time: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Decision {
    PassThrough,
    Consumed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Axis {
    Undecided,
    Vertical,
    Horizontal,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Presentation {
    Revealed,
    Concealed,
    Moving { fraction: f64, opening: bool, tracking: bool },
}

#[derive(Clone, Debug)]
pub struct StoryReveal {
    enabled: bool,
    fraction: f64,
    spring: Option<Spring>,
    glide: Option<Glide>,
    glide_offset: f64,
    pending_table_delta: f64,
    caught_target: Option<f64>,
    last_time: f64,
    axis: Axis,
    drives_header: bool,
    started_revealed: bool,
    active: bool,
    started_at_top: bool,
    collapsed: bool,
    momentum_passes: bool,
    earliest_late_time: f64,
    samples: VecDeque<(f64, f64)>,
    opens_after_scroll: bool,
}

impl StoryReveal {
    pub fn new(revealed: bool, opens_after_scroll: bool) -> Self {
        Self {
            enabled: true,
            fraction: if revealed { 1.0 } else { 0.0 },
            spring: None,
            glide: None,
            glide_offset: 0.0,
            pending_table_delta: 0.0,
            caught_target: None,
            last_time: 0.0,
            axis: Axis::Undecided,
            drives_header: false,
            started_revealed: false,
            active: false,
            started_at_top: false,
            collapsed: false,
            momentum_passes: true,
            earliest_late_time: f64::INFINITY,
            samples: VecDeque::new(),
            opens_after_scroll,
        }
    }

    pub fn fraction(&self) -> f64 {
        self.fraction
    }

    pub fn spring(&self) -> Option<Spring> {
        self.spring
    }

    pub fn glide(&self) -> Option<Glide> {
        self.glide
    }

    pub fn glide_offset(&self) -> f64 {
        self.glide_offset
    }

    pub fn pending_table_delta(&self) -> f64 {
        self.pending_table_delta
    }

    pub fn caught_target(&self) -> Option<f64> {
        self.caught_target
    }

    pub fn last_time(&self) -> f64 {
        self.last_time
    }

    pub fn axis(&self) -> Axis {
        self.axis
    }

    pub fn drives_header(&self) -> bool {
        self.drives_header
    }

    pub fn sample_count(&self) -> usize {
        self.samples.len()
    }

    pub fn is_animating(&self) -> bool {
        self.spring.is_some() || self.glide.is_some()
    }

    pub fn is_tracking(&self) -> bool {
        self.active && self.drives_header
    }

    pub fn is_settled_revealed(&self) -> bool {
        !self.is_animating() && !self.is_tracking() && self.fraction >= 1.0
    }

    pub fn presentation(&self) -> Presentation {
        if self.is_settled_revealed() {
            return Presentation::Revealed;
        }
        if !self.is_tracking() && self.spring.is_none() && self.fraction <= 0.0 {
            return Presentation::Concealed;
        }
        let target = match self.spring {
            Some(spring) => spring.target,
            None if self.glide.is_some() => 0.0,
            None => self.nearest_end(),
        };
        Presentation::Moving {
            fraction: larger(0.0, smaller(1.0, self.fraction)),
            opening: target >= 1.0,
            tracking: self.is_tracking(),
        }
    }

    pub fn set_enabled(&mut self, enabled: bool) {
        let was = std::mem::replace(&mut self.enabled, enabled);
        if !enabled && was {
            self.end_gesture();
            if !self.is_animating() && self.is_partial() {
                self.resume_caught(self.last_time);
            }
        }
    }

    pub fn take_table_delta(&mut self) -> Option<f64> {
        let delta = std::mem::replace(&mut self.pending_table_delta, 0.0);
        (delta != 0.0).then_some(delta)
    }

    pub fn stop_glide(&mut self) {
        self.glide = None;
        self.pending_table_delta = 0.0;
    }

    pub fn handle(&mut self, input: Input, table_offset: f64) -> Decision {
        if !self.enabled {
            return Decision::PassThrough;
        }
        self.last_time = larger(self.last_time, input.time);
        let decision = self.route(input, table_offset);
        if decision == Decision::PassThrough
            && input.phase != Phase::MayBegin
            && !self.drives_header
            && !self.is_animating()
            && self.is_partial()
        {
            self.resume_caught(self.last_time);
        }
        decision
    }

    pub fn table_did_scroll(&mut self, offset: f64, time: f64) {
        if !self.enabled
            || self.is_tracking()
            || self.glide.is_some()
            || self.fraction.partial_cmp(&0.0) != Some(Ordering::Greater)
        {
            return;
        }
        if offset > SCROLLED_AWAY && self.spring.is_none_or(|spring| spring.target != 0.0) {
            self.start_spring(0.0, 0.0, time);
        }
    }

    pub fn set_revealed(&mut self, revealed: bool, animated: bool, time: f64) {
        self.end_gesture();
        self.stop_glide();
        self.caught_target = None;
        self.last_time = larger(self.last_time, time);
        let target = if revealed { 1.0 } else { 0.0 };
        if !animated {
            self.spring = None;
            self.fraction = target;
        } else if self.spring.is_none_or(|spring| spring.target != target) && self.fraction != target {
            self.start_spring(target, 0.0, time);
        } else if self.fraction == target {
            self.spring = None;
        }
    }

    pub fn finish_if_partial(&mut self, time: f64) {
        if !self.enabled || self.is_animating() || self.is_tracking() || !self.is_partial() {
            return;
        }
        self.resume_caught(larger(time, self.last_time));
    }

    pub fn advance(&mut self, time: f64) -> bool {
        self.last_time = larger(self.last_time, time);
        if let Some(glide) = self.glide {
            self.fraction = glide.fraction(time);
            let offset = glide.table_offset(time);
            self.pending_table_delta += offset - self.glide_offset;
            self.glide_offset = offset;
            if glide.is_finished(time) {
                self.fraction = 0.0;
                self.glide = None;
            }
            return true;
        }
        let Some(spring) = self.spring else {
            return false;
        };
        if spring.is_settled(time) {
            self.fraction = spring.target;
            self.spring = None;
        } else {
            self.fraction = larger(0.0, smaller(1.0, spring.value(time)));
        }
        true
    }

    fn is_partial(&self) -> bool {
        self.fraction > 0.0 && self.fraction < 1.0
    }

    fn nearest_end(&self) -> f64 {
        if self.fraction >= 0.5 { 1.0 } else { 0.0 }
    }

    fn route(&mut self, input: Input, table_offset: f64) -> Decision {
        let at_top = table_offset <= TOP_TOLERANCE;
        if input.momentum != Momentum::None {
            return self.handle_momentum(input, at_top);
        }
        match input.phase {
            Phase::MayBegin => {
                self.catch_motion(at_top);
                Decision::PassThrough
            }
            Phase::Began | Phase::Changed | Phase::Stationary => {
                if input.phase == Phase::Began || !self.active {
                    self.begin_gesture(at_top);
                }
                self.track(input, table_offset)
            }
            Phase::Ended | Phase::Cancelled => self.finish_gesture(input, table_offset),
            Phase::None => self.handle_wheel(input, at_top),
        }
    }

    fn begin_gesture(&mut self, at_top: bool) {
        self.catch_motion(at_top);
        self.active = true;
        self.started_at_top = at_top;
        self.drives_header = false;
        self.axis = Axis::Undecided;
        self.samples.clear();
        self.earliest_late_time = f64::INFINITY;
        self.momentum_passes = true;
        self.started_revealed = self.fraction >= 1.0;
    }

    fn end_gesture(&mut self) {
        self.active = false;
        self.drives_header = false;
        self.collapsed = false;
        self.axis = Axis::Undecided;
        self.samples.clear();
        self.earliest_late_time = f64::INFINITY;
    }

    fn catch_motion(&mut self, at_top: bool) {
        if !(self.glide.is_some() || (self.spring.is_some() && at_top)) {
            return;
        }
        let target = self.spring.map_or(0.0, |spring| spring.target);
        self.advance(self.last_time);
        self.spring = None;
        self.glide = None;
        self.caught_target = self.is_partial().then_some(target);
    }

    fn resume_caught(&mut self, time: f64) {
        let target = self.caught_target.unwrap_or_else(|| self.nearest_end());
        self.start_spring(target, 0.0, time);
    }

    fn track(&mut self, input: Input, table_offset: f64) -> Decision {
        let at_top = table_offset <= TOP_TOLERANCE;
        if table_offset > SCROLLED_AWAY {
            self.started_at_top = false;
        }
        if self.axis == Axis::Undecided {
            if input.delta_x == 0.0 && input.delta_y == 0.0 {
                if self.started_revealed && !self.drives_header {
                    return Decision::PassThrough;
                }
                let may_drive = at_top && (self.fraction > 0.0 || self.started_at_top);
                return if self.drives_header || may_drive { Decision::Consumed } else { Decision::PassThrough };
            }
            let sideways = input.delta_x.abs() > input.delta_y.abs();
            self.axis = if sideways { Axis::Horizontal } else { Axis::Vertical };
        }
        if self.axis != Axis::Vertical {
            return Decision::PassThrough;
        }
        let delta = input.delta_y;
        if self.started_revealed && !self.drives_header && self.fraction >= 1.0 && delta > 0.0 {
            return Decision::PassThrough;
        }
        let opens = (self.started_at_top || self.opens_after_scroll) && delta > 0.0;
        let can_drive = at_top && (self.fraction > 0.0 || opens);
        if !(can_drive || self.drives_header) {
            self.collapsed = false;
            return Decision::PassThrough;
        }
        if !can_drive && self.fraction <= 0.0 {
            self.drives_header = false;
            self.collapsed = false;
            return Decision::PassThrough;
        }
        self.drives_header = true;
        self.caught_target = None;
        self.record(delta, input.time);
        let next = self.fraction + delta / SPAN;
        if next <= 0.0 {
            self.fraction = 0.0;
            self.drives_header = false;
            self.collapsed = true;
            return Decision::Consumed;
        }
        self.collapsed = false;
        self.fraction = smaller(1.0, next);
        Decision::Consumed
    }

    fn finish_gesture(&mut self, input: Input, table_offset: f64) -> Decision {
        let drove = self.drives_header;
        let collapsed = self.collapsed;
        let velocity = self.velocity(input.time);
        self.end_gesture();
        if !drove {
            self.momentum_passes = true;
            if collapsed && velocity < -FLICK_VELOCITY {
                self.start_glide(-velocity, table_offset, input.time);
                return Decision::Consumed;
            }
            return Decision::PassThrough;
        }
        let flick = velocity.abs() > FLICK_VELOCITY && self.is_partial();
        let open = if flick { velocity > 0.0 } else { self.fraction >= 0.5 };
        let target = if open { 1.0 } else { 0.0 };
        self.momentum_passes = false;
        if target == 0.0 && velocity < -FLICK_VELOCITY {
            self.start_glide(-velocity, table_offset, input.time);
            return Decision::Consumed;
        }
        if self.fraction != target {
            self.start_spring(target, velocity / SPAN, input.time);
        }
        Decision::Consumed
    }

    fn handle_momentum(&mut self, input: Input, at_top: bool) -> Decision {
        if self.glide.is_some() {
            return Decision::Consumed;
        }
        if let Some(spring) = self.spring {
            if spring.target == 0.0 && self.momentum_passes && input.delta_y < 0.0 {
                return Decision::PassThrough;
            }
            return Decision::Consumed;
        }
        if self.fraction > 0.0 {
            if input.delta_y < 0.0 && at_top {
                self.fraction = larger(0.0, self.fraction + input.delta_y / SPAN);
            }
            return Decision::Consumed;
        }
        Decision::PassThrough
    }

    fn handle_wheel(&mut self, input: Input, at_top: bool) -> Decision {
        if input.precise {
            if !(at_top && input.delta_y.abs() >= input.delta_x.abs() && input.delta_y != 0.0) {
                return Decision::PassThrough;
            }
            if input.delta_y < 0.0 && self.fraction <= 0.0 {
                return Decision::PassThrough;
            }
        }
        self.end_gesture();
        if self.glide.is_some() {
            self.catch_motion(at_top);
        }
        if !(at_top && input.delta_y != 0.0) {
            return Decision::PassThrough;
        }
        if input.delta_y > 0.0 {
            if self.fraction < 1.0 && self.spring.is_none_or(|spring| spring.target != 1.0) {
                self.start_spring(1.0, 0.0, input.time);
            }
            return Decision::Consumed;
        }
        if self.fraction > 0.0 && self.spring.is_none_or(|spring| spring.target != 0.0) {
            self.start_spring(0.0, 0.0, input.time);
            return Decision::Consumed;
        }
        Decision::PassThrough
    }

    fn start_glide(&mut self, speed: f64, table_offset: f64, time: f64) {
        self.spring = None;
        self.caught_target = None;
        self.glide = Some(Glide { start: time, from_fraction: self.fraction, from_offset: table_offset, speed });
        self.glide_offset = table_offset;
        self.pending_table_delta = 0.0;
    }

    fn start_spring(&mut self, target: f64, velocity: f64, time: f64) {
        self.caught_target = None;
        let omega = if target > self.fraction { OMEGA_REVEAL } else { OMEGA_COLLAPSE };
        self.spring = Some(Spring { omega, target, from: self.fraction, velocity, start: time });
    }

    fn record(&mut self, delta: f64, time: f64) {
        let horizon = time - VELOCITY_WINDOW * 2.0;
        while self.samples.front().is_some_and(|sample| sample.0 < horizon) {
            self.samples.pop_front();
        }
        if self.earliest_late_time < horizon {
            self.earliest_late_time = f64::INFINITY;
            let mut last = f64::NEG_INFINITY;
            self.samples.retain(|&(t, _)| {
                if t < horizon {
                    return false;
                }
                if last.is_nan() || t < last {
                    self.earliest_late_time = self.earliest_late_time.min(t);
                }
                last = t;
                true
            });
        }
        if self.samples.back().is_some_and(|last| last.0.is_nan() || time < last.0) {
            self.earliest_late_time = self.earliest_late_time.min(time);
        }
        self.samples.push_back((time, delta));
    }

    fn velocity(&self, time: f64) -> f64 {
        let since = time - VELOCITY_WINDOW;
        let mut recent = self.samples.iter().filter(|sample| sample.0 >= since);
        let Some(first) = recent.next() else {
            return 0.0;
        };
        let Some(second) = recent.next() else {
            return 0.0;
        };
        let span = larger(time - first.0, 1.0 / 120.0);
        recent.fold(0.0 + first.1 + second.1, |total, sample| total + sample.1) / span
    }
}
