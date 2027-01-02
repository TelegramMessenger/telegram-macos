// Ported with the Swift from hls.js v1.7.3 (src/utils/ewma.ts, src/utils/ewma-bandwidth-estimator.ts),
// Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

const FAST_HALF_LIFE: f64 = 3.0;
const SLOW_HALF_LIFE: f64 = 9.0;
const MIN_WEIGHT: f64 = 0.001;
const MIN_DELAY_MS: f64 = 50.0;

/// A moving average that halves the weight of the past after every `half_life` of new weight.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Average {
    alpha: f64,
    raw: f64,
    weight: f64,
    filled: f64,
}

impl Average {
    pub fn new(half_life: f64) -> Self {
        Self { alpha: (0.5_f64.ln() / half_life).exp(), raw: 0.0, weight: 0.0, filled: 0.0 }
    }

    pub fn sample(&mut self, weight: f64, value: f64) {
        let kept = self.alpha.powf(weight);
        self.raw = value * (1.0 - kept) + kept * self.raw;
        self.weight += weight;
        self.filled = 1.0 - self.alpha.powf(self.weight);
    }

    pub fn weight(&self) -> f64 {
        self.weight
    }

    pub fn estimate(&self) -> f64 {
        if self.filled == 0.0 { self.raw } else { self.raw / self.filled }
    }

    /// The same estimate, as if one sample of this weight had given it.
    pub fn with_weight(&self, weight: f64) -> Self {
        let filled = 1.0 - self.alpha.powf(weight);
        Self { alpha: self.alpha, raw: self.estimate() * filled, weight, filled }
    }
}

/// The bits a second of a network. It falls fast and grows slowly.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Estimator {
    default: f64,
    fast: Average,
    slow: Average,
}

impl Estimator {
    pub fn new(default: f64) -> Self {
        Self { default, fast: Average::new(FAST_HALF_LIFE), slow: Average::new(SLOW_HALF_LIFE) }
    }

    pub fn sample(&mut self, duration_ms: f64, bytes: i64) {
        if bytes <= 0 {
            return;
        }
        let bytes = bytes as f64;
        let seconds = duration_ms.max(MIN_DELAY_MS.min(bytes / 100_000.0)) / 1000.0;
        let rate = 8.0 * bytes / seconds;
        self.fast.sample(seconds, rate);
        self.slow.sample(seconds, rate);
    }

    pub fn can_estimate(&self) -> bool {
        self.fast.weight >= MIN_WEIGHT
    }

    pub fn estimate(&self) -> f64 {
        if self.can_estimate() { self.fast.estimate().min(self.slow.estimate()) } else { self.default }
    }

    /// The same estimate with less of a past behind it, so that the next samples move it more.
    pub fn aged(&self, max_weight: f64, decay: f64) -> Self {
        let age = |average: &Average| average.with_weight(max_weight.min(average.weight) * decay);
        Self { default: self.default, fast: age(&self.fast), slow: age(&self.slow) }
    }
}
