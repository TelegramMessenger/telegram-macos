use crate::Pair;
use std::collections::VecDeque;

#[derive(Default, Debug, Clone, Copy, PartialEq)]
pub struct Sample {
    pub time: f64,
    pub path: Pair,
    pub flow: Pair,
}

#[derive(Default)]
pub struct Drift {
    samples: VecDeque<Sample>,
    path_time: f64,
    path: Pair,
    flow_time: Option<f64>,
    flow: Pair,
}

impl Drift {
    pub fn heading(time: f64) -> f64 {
        1.2 * (0.025 * time).sin() + 0.6 * (0.016 * time + 1.0).sin()
    }

    pub fn path(&mut self, target: f64) -> Pair {
        let mut remaining = target - self.path_time;
        if remaining.abs() > 600.0 {
            self.path_time = target;
            return self.path;
        }
        while remaining.abs() > 1e-9 {
            let dt = remaining.clamp(-1.0 / 60.0, 1.0 / 60.0);
            let mid = Self::heading(self.path_time + dt / 2.0);
            self.path[0] += mid.cos() * dt;
            self.path[1] += mid.sin() * dt;
            self.path_time += dt;
            remaining -= dt;
        }
        self.path
    }

    pub fn flow(&mut self, target: f64, tilt: Pair) -> Pair {
        let last = self.flow_time.unwrap_or(target);
        if target >= last || self.flow_time.is_none() {
            self.flow_time = Some(target);
        }
        if target > last && target - last < 0.5 {
            self.flow[0] += tilt[0] * 120.0 * (target - last);
            self.flow[1] += -tilt[1] * 120.0 * (target - last);
        }
        self.flow
    }

    pub fn record(&mut self, sample: Sample) {
        if self.samples.back().is_some_and(|last| sample.time <= last.time) {
            return;
        }
        self.samples.push_back(sample);
        if sample.time - self.samples[0].time > 0.6 {
            self.samples.drain(..(self.samples.len() - 1).min(8));
        }
    }

    pub fn sample(&self, time: f64) -> Sample {
        let Some(&last) = self.samples.back() else {
            return Sample { time, ..Sample::default() };
        };
        if time >= last.time {
            return last;
        }
        if time <= self.samples[0].time {
            return self.samples[0];
        }
        let mut lo = 0;
        let mut hi = self.samples.len() - 1;
        while lo < hi {
            let mid = (lo + hi).div_ceil(2);
            if self.samples[mid].time <= time {
                lo = mid;
            } else {
                hi = mid - 1;
            }
        }
        let a = self.samples[lo];
        let b = self.samples[(lo + 1).min(self.samples.len() - 1)];
        let k = if b.time > a.time { (time - a.time) / (b.time - a.time) } else { 0.0 };
        let mix = |x: Pair, y: Pair| std::array::from_fn(|i| x[i] + (y[i] - x[i]) * k);
        Sample { time, path: mix(a.path, b.path), flow: mix(a.flow, b.flow) }
    }
}
