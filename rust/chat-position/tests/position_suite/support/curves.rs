use telegram_chat_position::*;

pub const EASE_OUT_X1: f64 = 0.0;
pub const EASE_OUT_Y1: f64 = 0.0;
pub const EASE_OUT_X2: f64 = 0.58_f32 as f64;
pub const EASE_OUT_Y2: f64 = 1.0;

pub const NAV_X1: f64 = 0.5;
pub const NAV_Y1: f64 = (1.0_f32 + 0.4_f32 / 3.0_f32) as f64;

pub const EASE_OUT_MAX_SLOPE: f64 = EASE_OUT_Y2 / EASE_OUT_X2;
pub const NAVIGATION_MAX_SLOPE: f64 = NAV_Y1 / NAV_X1;
pub const LINE_SCROLL_POINTS: f64 = 24.0;

pub fn progress(curve: MotionCurve, elapsed: f64) -> f64 {
    match curve {
        MotionCurve::EaseOut { duration } => {
            if !(duration > 0.0) {
                return 1.0;
            }
            bezier((elapsed / duration).clamp(0.0, 1.0), EASE_OUT_X1, EASE_OUT_Y1, EASE_OUT_X2, EASE_OUT_Y2).clamp(0.0, 1.0)
        }
        MotionCurve::Bezier { x1, y1, x2, y2, duration } => {
            if !(duration > 0.0) {
                return 1.0;
            }
            bezier((elapsed / duration).clamp(0.0, 1.0), x1, y1, x2, y2).clamp(0.0, 1.0)
        }
        MotionCurve::Spring { duration, delay, .. } => {
            if !(duration > 0.0) {
                return 1.0;
            }
            ((elapsed - delay).max(0.0) / duration).min(1.0)
        }
    }
}

pub fn bezier(x: f64, x1: f64, y1: f64, x2: f64, y2: f64) -> f64 {
    if !(x > 0.0) {
        return 0.0;
    }
    if !(x < 1.0) {
        return 1.0;
    }
    let eval = |s: f64, p1: f64, p2: f64| -> f64 {
        let u = 1.0 - s;
        3.0 * u * u * s * p1 + 3.0 * u * s * s * p2 + s * s * s
    };
    let mut lo = 0.0;
    let mut hi = 1.0;
    for _ in 0..30 {
        let mid = (lo + hi) / 2.0;
        if eval(mid, x1, x2) < x {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    eval((lo + hi) / 2.0, y1, y2)
}

#[derive(Clone, Debug)]
pub struct VirtualClock {
    pub now: PositionTime,
    pending: Vec<TimerRequest>,
}

impl VirtualClock {
    pub const FRAME: f64 = 1.0 / 120.0;

    pub fn new(start: PositionTime) -> Self {
        Self { now: start, pending: Vec::new() }
    }

    pub fn schedule(&mut self, request: TimerRequest) {
        self.cancel(request.kind);
        let idx = self.pending.iter().position(|r| request.at < r.at).unwrap_or(self.pending.len());
        self.pending.insert(idx, request);
    }

    pub fn cancel(&mut self, kind: TimerKind) {
        if let Some(idx) = self.pending.iter().position(|r| r.kind == kind) {
            self.pending.remove(idx);
        }
    }

    pub fn pop_due(&mut self, limit: PositionTime) -> Option<TimerRequest> {
        if let Some(&first) = self.pending.first() {
            if first.at <= limit {
                self.pending.remove(0);
                if first.at > self.now {
                    self.now = first.at;
                }
                return Some(first);
            }
        }
        None
    }

    pub fn finish_advance(&mut self, limit: PositionTime) {
        if limit > self.now {
            self.now = limit;
        }
    }
}
