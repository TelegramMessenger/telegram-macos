use crate::spectrum::{HALF, LANES, Spectrum};
use std::ops::RangeInclusive;

pub const LENGTH: usize = 2048;
pub const HOP: usize = 512;
const LARGEST_USED: usize = 65536;
const BATCH: usize = 8 * LENGTH;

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
    previous: [f32; HALF],
    pending: Vec<f32>,
    used: usize,
    start: f64,
}

impl Features {
    pub fn new(rate: f64) -> Option<Features> {
        let width = rate / LENGTH as f64;
        let top = ((9000.0 / width) as usize).min(HALF - 1);
        (rate > 0.0).then(|| Features {
            rate,
            bass: ((30.0 / width) as usize).max(1)..=((160.0 / width) as usize).max(2),
            top,
            spectrum: Spectrum::new((top + 1).div_ceil(LANES)),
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
        match channels {
            1 => self.consume(samples.iter().map(|&x| f32::from(x) * scale)),
            2 => self.consume(
                samples.as_chunks::<2>().0.iter().map(|&[left, right]| (f32::from(left) + f32::from(right)) * scale),
            ),
            _ => self.consume(
                samples.chunks_exact(channels).map(|row| row.iter().fold(0.0, |sum, &x| sum + f32::from(x)) * scale),
            ),
        }
    }

    pub fn append(&mut self, samples: &[f32]) -> Vec<Frame> {
        self.consume(samples.iter().copied())
    }

    fn consume(&mut self, mut samples: impl ExactSizeIterator<Item = f32>) -> Vec<Frame> {
        let count = (self.pending.len() + samples.len()).saturating_sub(LENGTH - HOP) / HOP;
        let mut frames = Vec::with_capacity(count);
        while samples.len() > 0 {
            let available = BATCH - self.pending.len();
            self.pending.extend(samples.by_ref().take(available));
            let mut done = 0;
            while done + LENGTH <= self.pending.len() {
                frames.push(self.frame(done));
                done += HOP;
                self.used += HOP;
            }
            self.pending.drain(..done);
        }
        if self.used >= LARGEST_USED {
            self.start += self.used as f64 / self.rate;
            self.used = 0;
        }
        frames
    }

    fn frame(&mut self, from: usize) -> Frame {
        self.spectrum.transform(&self.pending[from..from + LENGTH]);
        let (mut bass, mut all, mut flux) = (0.0, 0.0, 0.0);
        for (index, powers) in self.spectrum.powers().enumerate() {
            let roots = powers.map(f32::sqrt);
            for lane in 0..LANES {
                let bin = index * LANES + lane;
                if bin == 0 || bin > self.top {
                    continue;
                }
                let power = powers[lane];
                all += power;
                if self.bass.contains(&bin) {
                    bass += power;
                }
                let level = roots[lane].ln_1p();
                flux += (level - self.previous[bin]).max(0.0);
                self.previous[bin] = level;
            }
        }
        let decibels = |power: f32| 10.0 * (power + 1e-6).log10();
        let time = self.start + self.used as f64 / self.rate;
        Frame { time, bass: decibels(bass), level: decibels(all), flux }
    }
}
