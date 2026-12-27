pub const DOCUMENT_MINIMUM: f64 = 60.;
pub const WEB_KIT_FALLBACK: f64 = 320.;
pub const BACKOFF_START: f64 = 10.;
pub const BACKOFF_LIMIT: f64 = 300.;

pub fn safe_area(width: f64, height: f64, overlays: bool, rtl: bool) -> [f64; 3] {
    if !(overlays && width > 0. && height > 0.) {
        return [0.; 3];
    }
    let mut area = [(height + 8.).ceil().min(64.), 0., 0.];
    area[if rtl { 1 } else { 2 }] = (width + 8.).ceil().min(200.);
    area
}

pub fn changed(previous: f64, current: f64) -> bool {
    current > 0. && (current - previous).abs() > 0.5
}

pub fn backoff(current: f64, start: f64, limit: f64) -> f64 {
    if current == 0. {
        start
    } else if limit < current * 2. {
        limit
    } else {
        current * 2.
    }
}

pub struct Gate {
    pub window: f64,
    pub interval: f64,
    last: f64,
}

impl Default for Gate {
    fn default() -> Self {
        Self { window: 2., interval: 0.7, last: f64::NEG_INFINITY }
    }
}

impl Gate {
    pub fn allow(&mut self, now: f64, since_input: f64) -> bool {
        if since_input >= 0. && since_input <= self.window && now - self.last >= self.interval {
            self.last = now;
            true
        } else {
            false
        }
    }

    pub fn reset(&mut self) {
        self.last = f64::NEG_INFINITY;
    }
}
