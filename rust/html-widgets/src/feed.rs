use std::ops::Range;

pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub fn empty(&self) -> bool {
        self.x == f64::INFINITY || self.y == f64::INFINITY || self.width == 0. || self.height == 0.
    }

    fn top(&self) -> f64 {
        self.y + if self.height > 0. { 0. } else { self.height }
    }

    fn bottom(&self) -> f64 {
        self.y + if self.height < 0. { 0. } else { self.height }
    }

    pub fn rows(&self, viewport: &Self, count: i64, visible: impl FnOnce(f64) -> (i64, i64)) -> Range<i64> {
        if count <= 0 {
            return 0..0;
        }
        let inset = 0f64.max(viewport.top() - self.top()).max(self.bottom() - viewport.bottom());
        let (location, length) = visible(inset);
        if location >= count || length <= 0 {
            return 0..0;
        }
        let start = location.max(0);
        start..location.saturating_add(length).clamp(start, count)
    }
}

pub struct PrepareBudget {
    pub window: f64,
    pub per_window: f64,
    start: f64,
    used: f64,
}

impl Default for PrepareBudget {
    fn default() -> Self {
        Self { window: 0.25, per_window: 0.06, start: 0., used: 0. }
    }
}

impl PrepareBudget {
    pub fn take(&mut self, now: f64, wanted: f64) -> f64 {
        if now - self.start > self.window {
            self.start = now;
            self.used = 0.;
        }
        let left = self.per_window - self.used;
        let allowed = if left < wanted { left } else { wanted };
        if allowed > 0. { allowed } else { 0. }
    }

    pub fn spent(&mut self, elapsed: f64) {
        self.used += elapsed;
    }
}
