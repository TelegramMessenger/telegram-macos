use crate::{
    features::Frame,
    pulse::{Hit, Pulse},
    tempo,
};

const KEPT: f64 = 24.0;
const WINDOW: f64 = 10.0;
const INTERVAL: f64 = 1.0;
const LEAD: f64 = 2.0;
const FEWEST: usize = 210;
const DROPPED_AT_ONCE: usize = 256;
const SAME_TEMPO: f64 = 0.04;
const STRONGER: f32 = 1.15;

struct Envelope {
    up: f32,
    down: f32,
    decibels: Vec<f32>,
    range: Option<[f32; 2]>,
    values: Vec<f32>,
    last: f32,
}

impl Envelope {
    fn new(rate: f64, attack: f64, release: f64) -> Envelope {
        let step = |seconds: f64| (1.0 - (-1.0 / (seconds * rate)).exp()) as f32;
        Envelope {
            up: step(attack),
            down: step(release),
            decibels: Vec::new(),
            range: None,
            values: Vec::new(),
            last: 0.0,
        }
    }

    fn clear(&mut self) {
        self.decibels.clear();
        self.values.clear();
        (self.range, self.last) = (None, 0.0);
    }

    fn drop_first(&mut self, count: usize) {
        self.decibels.drain(..count);
        self.values.drain(..count.min(self.values.len()));
    }

    fn follow(&mut self) {
        let Some([low, high]) = self.range else { return };
        for decibels in &self.decibels[self.values.len()..] {
            let value = ((decibels - low) / (high - low).max(1e-3)).clamp(0.0, 1.0);
            self.last += (value - self.last) * if value > self.last { self.up } else { self.down };
            self.values.push(self.last);
        }
    }

    fn fit(&mut self) {
        let fitted = [10, 98].map(|share| tempo::place(&self.decibels, share));
        self.range = Some(
            self.range.map_or(fitted, |[low, high]| [low + (fitted[0] - low) * 0.3, high + (fitted[1] - high) * 0.3]),
        );
        self.follow();
    }

    fn at(&self, index: usize, share: f32) -> f64 {
        f64::from(self.values[index] * (1.0 - share) + self.values[index + 1] * share)
    }
}

#[derive(Clone, Copy)]
struct Grid {
    period: f64,
    anchor: f64,
    anchor_index: i64,
    strong: usize,
}

impl Grid {
    fn index(&self, time: f64) -> i64 {
        self.anchor_index + ((time - self.anchor) / self.period + 1e-9).floor() as i64
    }

    fn time(&self, index: i64) -> f64 {
        self.anchor + (index - self.anchor_index) as f64 * self.period
    }
}

pub struct Beats {
    rate: f64,
    times: Vec<f64>,
    flux: Vec<f32>,
    bass: Envelope,
    energy: Envelope,
    grid: Option<Grid>,
    other_tempo: Option<f64>,
    onsets: Option<(f64, Vec<f32>)>,
    last_fit: f64,
}

impl Beats {
    pub fn new(rate: f64) -> Beats {
        Beats {
            rate,
            times: Vec::new(),
            flux: Vec::new(),
            bass: Envelope::new(rate, 0.02, 0.18),
            energy: Envelope::new(rate, 0.05, 0.4),
            grid: None,
            other_tempo: None,
            onsets: None,
            last_fit: f64::NEG_INFINITY,
        }
    }

    pub fn tempo(&self) -> Option<f64> {
        self.grid.map(|grid| 60.0 / grid.period)
    }

    pub fn reset(&mut self) {
        self.times.clear();
        self.flux.clear();
        self.bass.clear();
        self.energy.clear();
        (self.grid, self.other_tempo, self.onsets) = (None, None, None);
        self.last_fit = f64::NEG_INFINITY;
    }

    pub fn append(&mut self, frames: &[Frame]) {
        for frame in frames {
            let step = self.times.last().map(|last| frame.time - last);
            if step.is_some_and(|step| step <= 0.5 / self.rate || step > 0.25) {
                self.reset();
            }
            self.times.push(frame.time);
            self.flux.push(frame.flux);
            self.bass.decibels.push(frame.bass);
            self.energy.decibels.push(frame.level);
            self.bass.follow();
            self.energy.follow();
        }
        let kept = (KEPT * self.rate) as usize;
        if self.times.len() > kept + DROPPED_AT_ONCE {
            let count = self.times.len() - kept;
            self.times.drain(..count);
            self.flux.drain(..count);
            self.bass.drop_first(count);
            self.energy.drop_first(count);
        }
        let is_due = self.times.last().is_some_and(|last| last - self.last_fit >= INTERVAL);
        if is_due && self.times.len() >= FEWEST {
            self.fit();
        }
    }

    pub fn sample(&self, time: f64) -> Option<Pulse> {
        let (grid, index) = (self.grid?, self.frame(time)?);
        if index + 1 >= self.bass.values.len() {
            return None;
        }
        let [from, to] = [self.times[index], self.times[index + 1]];
        let share = ((time - from) / (to - from).max(1e-6)).clamp(0.0, 1.0) as f32;
        let beat = grid.index(time);
        let hits = [beat, beat - 1, beat - 2].map(|index| {
            let hit = grid.time(index);
            let bar = if index.rem_euclid(4) as usize == grid.strong { 1.0 } else { 0.7 };
            let accent = f64::from(bar * (0.55 + 0.45 * self.strength(hit)));
            (hit >= self.times[0]).then_some(Hit { since: time - hit, accent })
        });
        Some(Pulse::new(self.bass.at(index, share), self.energy.at(index, share), hits, beat as f64, grid.period))
    }

    fn fit(&mut self) {
        let end = self.times.len();
        let start = end.saturating_sub((WINDOW * self.rate) as usize);
        let (from, now) = (self.times[start], self.times[end - 1]);
        self.last_fit = now;
        self.bass.fit();
        self.energy.fit();
        let onsets = tempo::onsets(&self.flux[start..], self.rate);
        let lag = tempo::lag(&onsets, self.rate);
        let fitted = lag.map(|lag| tempo::comb(&onsets, lag));
        self.onsets = Some((from, onsets));
        let Some((period, phase)) = fitted else {
            if self.energy.decibels[start..].iter().all(|&level| level <= -60.0) {
                self.grid = None;
                self.other_tempo = None;
            }
            return;
        };
        let is_new = self.grid.is_none();
        let mut grid = self.moved(period / self.rate, from + phase / self.rate, from.max(now - LEAD));
        let mut sums = [0.0f32; 4];
        for index in grid.index(from) + 1..=grid.index(now) {
            let bass = self.frame(grid.time(index)).and_then(|frame| self.bass.values.get(frame));
            sums[index.rem_euclid(4) as usize] += bass.unwrap_or(&0.0);
        }
        let strongest = (1..4).fold(0, |best, beat| if sums[best] < sums[beat] { beat } else { best });
        if is_new || sums[strongest] > sums[grid.strong] * STRONGER {
            grid.strong = strongest;
        }
        self.grid = Some(grid);
    }

    fn moved(&mut self, period: f64, anchor: f64, now: f64) -> Grid {
        let is_near = |other: f64| (period / other - 1.0).abs() < SAME_TEMPO;
        let Some(grid) = self.grid else {
            return Grid { period, anchor, anchor_index: 0, strong: 0 };
        };
        let anchor_index = grid.index(now);
        let beat = grid.time(anchor_index);
        if is_near(grid.period) {
            self.other_tempo = None;
            let fitted = anchor + ((beat - anchor) / period).round() * period;
            let period = grid.period + (period - grid.period) * 0.3;
            Grid { period, anchor: beat + (fitted - beat) * 0.3, anchor_index, ..grid }
        } else if self.other_tempo.take().is_some_and(is_near) {
            let anchor = anchor + ((now - anchor) / period).floor() * period;
            Grid { period, anchor, anchor_index, ..grid }
        } else {
            self.other_tempo = Some(period);
            grid
        }
    }

    fn frame(&self, time: f64) -> Option<usize> {
        self.times.partition_point(|start| *start <= time).checked_sub(1)
    }

    fn strength(&self, time: f64) -> f32 {
        let Some((start, onsets)) = &self.onsets else { return 0.5 };
        let place = (time - start) * self.rate;
        let is_inside = place >= 0.0 && place < (onsets.len() - 1) as f64;
        if is_inside { tempo::strength(onsets, place) } else { 0.5 }
    }
}
