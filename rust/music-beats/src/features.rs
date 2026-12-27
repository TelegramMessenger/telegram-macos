use crate::spectrum::{HALF, Spectrum};
use std::ops::RangeInclusive;

pub const LENGTH: usize = 2048;
pub const HOP: usize = 512;
const LARGEST_USED: usize = 65536;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    pub time: f64,
    pub bass: f32,
    pub level: f32,
    pub flux: f32,
}

pub struct Features {
    rate: f64,
    bass: RangeInclusive<usize>,
    top: usize,
    spectrum: Spectrum,
    powers: [f32; HALF],
    roots: [f32; HALF],
    previous: [f32; HALF],
    pending: Vec<f32>,
    used: usize,
    start: f64,
}

impl Features {
    pub fn new(rate: f64) -> Option<Features> {
        let width = rate / LENGTH as f64;
        (rate > 0.0).then(|| Features {
            rate,
            bass: ((30.0 / width) as usize).max(1)..=((160.0 / width) as usize).max(2),
            top: ((9000.0 / width) as usize).min(HALF - 1),
            spectrum: Spectrum::new(),
            powers: [0.0; HALF],
            roots: [0.0; HALF],
            previous: [0.0; HALF],
            pending: Vec::new(),
            used: 0,
            start: 0.0,
        })
    }

    pub fn reset(&mut self, time: f64) {
        self.pending.clear();
        self.used = 0;
        self.start = time;
        self.previous.fill(0.0);
    }

    pub fn buffered(&self) -> usize {
        self.used + self.pending.len()
    }

    pub fn next_time(&self) -> f64 {
        self.start + self.buffered() as f64 / self.rate
    }

    pub fn append_whole(&mut self, samples: &[i16], channels: usize) -> Vec<Frame> {
        if channels == 0 {
            return Vec::new();
        }
        let scale = 1.0 / (32768.0 * channels as f32);
        let mixed = |samples: &[i16]| samples.iter().fold(0.0, |sum, sample| sum + f32::from(*sample)) * scale;
        self.pending.extend(samples.chunks_exact(channels).map(mixed));
        self.frames()
    }

    pub fn append(&mut self, samples: &[f32]) -> Vec<Frame> {
        self.pending.extend_from_slice(samples);
        self.frames()
    }

    fn frames(&mut self) -> Vec<Frame> {
        let mut frames = Vec::new();
        let mut done = 0;
        while done + LENGTH <= self.pending.len() {
            frames.push(self.frame(done));
            done += HOP;
            self.used += HOP;
        }
        self.pending.drain(..done);
        if self.used >= LARGEST_USED {
            self.start += self.used as f64 / self.rate;
            self.used = 0;
        }
        frames
    }

    fn frame(&mut self, from: usize) -> Frame {
        self.spectrum.transform(&self.pending[from..from + LENGTH]);
        self.spectrum.powers(&mut self.powers);
        self.roots = self.powers.map(f32::sqrt);
        let (mut bass, mut all, mut flux) = (0.0, 0.0, 0.0);
        for bin in 1..=self.top {
            let power = self.powers[bin];
            all += power;
            if self.bass.contains(&bin) {
                bass += power;
            }
            let level = self.roots[bin].ln_1p();
            flux += (level - self.previous[bin]).max(0.0);
            self.previous[bin] = level;
        }
        let decibels = |power: f32| 10.0 * (power + 1e-6).log10();
        let time = self.start + self.used as f64 / self.rate;
        Frame { time, bass: decibels(bass), level: decibels(all), flux }
    }
}
