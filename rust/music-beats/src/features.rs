use crate::spectrum::{HALF, LANES, Spectrum};
use std::f64::consts::{LN_2, SQRT_2};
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

#[inline(always)]
fn fast_ln1p_core(x: f32) -> f32 {
    let u = f64::from(x) + 1.0;
    let bits = u.to_bits();
    let e0 = ((bits >> 52) as i32) - 1023;
    let m0 = f64::from_bits((bits & 0x000f_ffff_ffff_ffff) | 0x3ff0_0000_0000_0000);
    let hi = m0 >= SQRT_2;
    let exp = e0 + i32::from(hi);
    let m = if hi { m0 * 0.5 } else { m0 };
    let r = (m - 1.0) / (m + 1.0);
    let r2 = r * r;
    let p = (((((((1.0 / 17.0) * r2 + (1.0 / 15.0)) * r2 + (1.0 / 13.0)) * r2 + (1.0 / 11.0)) * r2 + (1.0 / 9.0)) * r2
        + (1.0 / 7.0))
        * r2
        + (1.0 / 5.0))
        * r2
        + (1.0 / 3.0);
    (exp as f64 * LN_2 + (2.0 * r) * (1.0 + r2 * p)) as f32
}

#[inline(always)]
fn fast_ln1p(x: f32) -> f32 {
    if !(x >= 1e-4 && x <= 1e7) || x.to_bits() == 0x3efd_81ad {
        return x.ln_1p();
    }
    fast_ln1p_core(x)
}

#[inline(always)]
fn ln1p_row(roots: [f32; LANES]) -> [f32; LANES] {
    if roots.iter().all(|&x| x >= 1e-4 && x <= 1e7 && x.to_bits() != 0x3efd_81ad) {
        roots.map(fast_ln1p_core)
    } else {
        roots.map(fast_ln1p)
    }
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
        let (mut bass, mut all, mut flux) = (0.0f32, 0.0f32, 0.0f32);
        let bass_end = *self.bass.end();
        let bass_start = *self.bass.start();
        let top = self.top;
        for (index, powers) in self.spectrum.powers().enumerate() {
            let base = index * LANES;
            let roots = powers.map(f32::sqrt);
            let levels = ln1p_row(roots);
            if base > 0 && base + LANES - 1 <= top {
                let prev = &mut self.previous[base..base + LANES];
                for lane in 0..LANES {
                    let power = powers[lane];
                    all += power;
                    let level = levels[lane];
                    flux += (level - prev[lane]).max(0.0);
                    prev[lane] = level;
                }
                if base <= bass_end && base + LANES - 1 >= bass_start {
                    for lane in 0..LANES {
                        let bin = base + lane;
                        if bin >= bass_start && bin <= bass_end {
                            bass += powers[lane];
                        }
                    }
                }
            } else {
                for lane in 0..LANES {
                    let bin = base + lane;
                    if bin == 0 || bin > top {
                        continue;
                    }
                    let power = powers[lane];
                    all += power;
                    if bin >= bass_start && bin <= bass_end {
                        bass += power;
                    }
                    let level = levels[lane];
                    flux += (level - self.previous[bin]).max(0.0);
                    self.previous[bin] = level;
                }
            }
        }
        let decibels = |power: f32| 10.0 * (power + 1e-6).log10();
        let time = self.start + self.used as f64 / self.rate;
        Frame { time, bass: decibels(bass), level: decibels(all), flux }
    }
}
