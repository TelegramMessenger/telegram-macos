const VELOCITY_TAU: f64 = 0.12;
const GAP_WEIGHT: f64 = 0.4;
const INITIAL_GAP: f64 = 0.5;
const STALL_FLOOR: f64 = 0.10;
const FINALIZE_TIME: f64 = 0.3;
const LONGEST_FRAME: f64 = 0.05;
const INITIAL_RATE: f64 = 40.0;

/// Swift's `min` and `max` of doubles.
fn min(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}

fn max(first: f64, second: f64) -> f64 {
    if second >= first { second } else { first }
}

pub struct Controller {
    revealed: f64,
    velocity: f64,
    gap: f64,
    last_sample: Option<(f64, i64)>,
    next_arrival: f64,
    chunks: usize,
    pub latest_length: i64,
    finalizing: bool,
    last_frame: Option<f64>,
    duration_multiplier: f64,
}

impl Controller {
    pub fn new(revealed: i64, length: i64, duration_multiplier: f64) -> Self {
        Self {
            revealed: revealed as f64,
            velocity: 0.0,
            gap: INITIAL_GAP,
            last_sample: None,
            next_arrival: 0.0,
            chunks: 0,
            latest_length: length,
            finalizing: false,
            last_frame: None,
            duration_multiplier: max(0.0001, duration_multiplier),
        }
    }

    pub fn observe(&mut self, length: i64, now: f64) {
        match self.last_sample {
            Some((time, last)) if length > last => {
                let since = max(now - time, 0.001);
                self.gap = GAP_WEIGHT * since + (1.0 - GAP_WEIGHT) * self.gap;
                self.arrived(length, now);
            }
            Some((time, last)) if length < last => self.last_sample = Some((time, length)),
            Some(_) => {}
            None => self.arrived(length, now),
        }
        self.shorten(length);
    }

    fn arrived(&mut self, length: i64, now: f64) {
        self.last_sample = Some((now, length));
        self.next_arrival = now + self.gap;
        self.chunks += 1;
    }

    fn shorten(&mut self, length: i64) {
        self.latest_length = length;
        if self.revealed > length as f64 {
            self.revealed = length as f64;
        }
    }

    pub fn finalize(&mut self, length: i64) {
        self.finalizing = true;
        self.shorten(length);
    }

    pub fn tick(&mut self, now: f64) -> (i64, bool) {
        let delta = min(now - self.last_frame.unwrap_or(now), LONGEST_FRAME);
        let length = self.latest_length as f64;
        let lag = max(0.0, length - self.revealed);
        let target = if self.finalizing {
            max(self.velocity, lag / FINALIZE_TIME)
        } else if self.chunks < 2 {
            if lag > 0.0 { INITIAL_RATE } else { 0.0 }
        } else {
            lag / max(STALL_FLOOR, self.next_arrival - now)
        };
        let smoothing = min(1.0, delta / VELOCITY_TAU);
        self.velocity += (target - self.velocity) * smoothing;
        self.revealed = min(length, self.revealed + self.velocity * delta / self.duration_multiplier);
        if delta > 0.0 && length - self.revealed < 1.0 {
            self.revealed = length;
        }
        self.last_frame = Some(now);
        (self.revealed as i64, self.finalizing && self.revealed >= length)
    }
}
