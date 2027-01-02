// Ported with the Swift from hls.js v1.7.3 (src/controller/abr-controller.ts),
// Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

use crate::{Estimator, Level};

/// The seconds before the first byte of a load, where nobody measures them. A video cannot see that byte arrive.
pub const FIRST_BYTE: f64 = 0.1;
pub const MAX_STARVATION: f64 = 4.0;
const STAY_FACTOR: f64 = 0.95;
const UP_FACTOR: f64 = 0.7;

/// What the choice of a level depends on.
#[derive(Clone, Copy, Debug)]
pub struct Conditions<'a> {
    pub levels: &'a [Level],
    /// The mean length of the segments of each level whose playlist is known.
    pub durations: &'a [Option<f64>],
    pub errors: &'a [u32],
    pub bottom: usize,
    pub top: usize,
    /// The level on screen.
    pub last_level: Option<usize>,
    pub last_duration: Option<f64>,
    /// How long the buffer lasts at the speed of playback.
    pub starvation: f64,
    pub first_byte: f64,
    pub playlist_seconds: f64,
}

/// What a level has to fit.
#[derive(Clone, Copy, Debug)]
pub struct Limits {
    pub bandwidth: f64,
    pub top: usize,
    pub seconds: f64,
    pub stay_factor: f64,
    pub up_factor: f64,
    /// A level without a playlist has no segment to load. Only the rule that gives up a load looks at such levels.
    pub allows_unknown: bool,
}

impl Limits {
    pub fn exact(bandwidth: f64, top: usize, seconds: f64) -> Self {
        Self { bandwidth, top, seconds, stay_factor: 1.0, up_factor: 1.0, allows_unknown: false }
    }

    pub fn careful(bandwidth: f64, top: usize, seconds: f64) -> Self {
        Self { stay_factor: STAY_FACTOR, up_factor: UP_FACTOR, ..Self::exact(bandwidth, top, seconds) }
    }
}

/// A load that is checked while it runs.
#[derive(Clone, Copy, Debug)]
pub struct Progress {
    pub level: usize,
    pub duration: f64,
    pub expected_bytes: i64,
    pub loaded_bytes: i64,
    pub elapsed_ms: f64,
    /// Zero during a pause.
    pub playback_rate: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Abandon {
    pub level: usize,
    /// The speed that the estimate went back to, when it was still too high with the abandoned load counted in.
    pub reset: Option<f64>,
    pub estimator: Estimator,
}

fn known(value: f64) -> Option<f64> {
    (value != 0.0 && !value.is_nan()).then_some(value)
}

impl Conditions<'_> {
    fn load_seconds(&self, bandwidth: f64, bits: f64, needs_playlist: bool) -> f64 {
        let playlist = if needs_playlist { self.first_byte + self.playlist_seconds } else { 0.0 };
        self.first_byte + bits / bandwidth + playlist
    }

    /// The highest level whose bits fit the bandwidth and whose next segment arrives in time.
    pub fn best_level(&self, limits: Limits) -> Option<usize> {
        let highest = self.levels.len().checked_sub(1)?;
        if highest == 0 {
            return Some(0);
        }
        let base = self.last_level.unwrap_or(highest);
        (self.bottom..=limits.top.min(highest)).rev().find(|&level| {
            let duration = self.durations[level];
            let is_last = self.last_level == Some(level);
            if duration.is_none() && !is_last && !limits.allows_unknown {
                return false;
            }
            let seconds = duration.and_then(known).or_else(|| self.last_duration.and_then(known)).unwrap_or(1.0);
            let bandwidth = limits.bandwidth * if level > base { limits.up_factor } else { limits.stay_factor };
            let bitrate = self.levels[level].bandwidth as f64;
            let load = self.load_seconds(bandwidth, bitrate * seconds, duration.is_none());
            bandwidth >= bitrate
                && (is_last || self.errors[level] == 0)
                && (load <= self.first_byte || !load.is_finite() || load < limits.seconds)
        })
    }

    /// The level of the next segment: one that never stops playback, else one that stops it for a moment.
    pub fn next_level(&self, estimate: f64, current: usize) -> usize {
        if self.levels.len() <= 1 {
            return current;
        }
        let patience = self.last_duration.and_then(known).map_or(MAX_STARVATION, |seconds| seconds.min(MAX_STARVATION));
        let lowest = self.levels[self.bottom].bandwidth;
        let is_cheaper = self.levels.get(current).is_some_and(|level| lowest < level.bandwidth);
        known(self.starvation)
            .and_then(|seconds| self.best_level(Limits::careful(estimate, self.top, seconds)))
            .or_else(|| self.best_level(Limits::careful(estimate, self.top, self.starvation + patience)))
            .unwrap_or(if is_cheaper { self.bottom } else { current })
    }

    /// The level that suits the network. Before the first sample that is the level that the chat loads ahead.
    pub fn target_level(&self, estimator: Option<&Estimator>, preload: usize) -> usize {
        match estimator {
            Some(known) if known.can_estimate() => {
                self.next_level(known.estimate(), self.last_level.unwrap_or(preload))
            }
            Some(seed) => {
                let seconds = self.starvation / 2.0 + MAX_STARVATION;
                self.best_level(Limits::exact(seed.estimate(), self.top, seconds)).unwrap_or(self.bottom)
            }
            None => preload.min(self.top),
        }
    }

    /// Whether a running load should give way to a lower level, because the buffer runs out before it ends.
    pub fn abandon(&self, load: &Progress, estimator: &Estimator) -> Option<Abandon> {
        let is_loaded = load.loaded_bytes > 0 && load.loaded_bytes >= load.expected_bytes;
        if load.level <= self.bottom || load.level >= self.levels.len() || is_loaded || load.playback_rate == 0.0 {
            return None;
        }
        let first_byte_ms = self.first_byte * 1000.0;
        let half_ms = 1000.0 * (load.duration / (load.playback_rate.abs() * 2.0));
        if load.elapsed_ms <= first_byte_ms.max(half_ms) {
            return None;
        }

        let estimate = estimator.estimate();
        let has_bytes = load.loaded_bytes > 0;
        let loaded = load.loaded_bytes as f64;
        let expected = load.loaded_bytes.max(load.expected_bytes) as f64;
        let mut streaming_ms = load.elapsed_ms - first_byte_ms;
        if streaming_ms < 1.0 {
            streaming_ms = load.elapsed_ms.min(loaded * 8.0 / estimate);
        }
        let rate = if has_bytes { loaded * 1000.0 / streaming_ms } else { 0.0 };
        let remaining =
            if rate == 0.0 { expected * 8.0 / estimate + self.first_byte } else { (expected - loaded) / rate };
        if remaining <= self.starvation {
            return None;
        }

        let bandwidth = if rate == 0.0 { estimate } else { rate * 8.0 };
        let in_time = self.starvation.min(load.duration + self.first_byte);
        let mut level = load.level - 1;
        let mut replacement = f64::INFINITY;
        while level > self.bottom {
            let bits = load.duration * self.levels[level].bandwidth as f64;
            replacement = self.load_seconds(bandwidth, bits, self.durations[level].is_none());
            if replacement < in_time {
                break;
            }
            level -= 1;
        }
        if replacement >= remaining || replacement > load.duration * 10.0 {
            return None;
        }

        let mut estimator = *estimator;
        if has_bytes {
            estimator.sample(load.elapsed_ms, load.loaded_bytes);
        }
        let bitrate = self.levels[level].bandwidth as f64;
        let mut reset = (estimator.estimate() * UP_FACTOR > bitrate).then_some(bitrate);
        let fitting = |bandwidth: f64, top: usize| {
            self.best_level(Limits { allows_unknown: true, ..Limits::exact(bandwidth, top, self.starvation) })
        };
        level = fitting(bitrate, level).unwrap_or(level);
        if remaining > replacement * 2.0 && level > self.bottom {
            level = fitting(self.levels[self.bottom].bandwidth as f64, level).unwrap_or(self.bottom);
            reset = Some(self.levels[level].bandwidth as f64);
        }
        if let Some(bandwidth) = reset {
            estimator = Estimator::new(bandwidth);
        }
        Some(Abandon { level, reset, estimator })
    }
}

/// A level at or above the wanted one that is on disk already costs no network, so the highest such level plays.
pub fn prefer_disk(target: usize, top: usize, is_on_disk: impl Fn(usize) -> bool) -> (usize, bool) {
    let target = target.min(top);
    match (target..=top).rev().find(|&level| is_on_disk(level)) {
        Some(level) => (level, true),
        None => (target, false),
    }
}
