use crate::audio::{ratio, taps};

const PHASES: usize = 512;

pub struct Track {
    input: u32,
    output: u32,
    source: usize,
    channels: usize,
    step: f64,
    half: usize,
    weights: Vec<f32>,
}

impl Track {
    pub fn new(input: u32, output: u32, source: usize, channels: usize) -> Option<Self> {
        if !(1..=2).contains(&source) || !(1..=2).contains(&channels) {
            return None;
        }
        let step = ratio(input, output)?;
        let reach = 16.0 * step.max(1.0);
        let half = if input == output { 0 } else { reach.ceil() as usize };
        let weights = if half == 0 {
            Vec::new()
        } else {
            taps(1 - half as isize, 2 * half, PHASES, 0.96 * (1.0 / step).min(1.0), reach, false)
        };
        Some(Self { input, output, source, channels, step, half, weights })
    }

    pub fn add(&self, samples: &[f32], first: i64, start: usize, offset: f64, volume: f32, mixed: &mut [f32]) -> bool {
        if !samples.len().is_multiple_of(self.source)
            || !mixed.len().is_multiple_of(self.channels)
            || !offset.is_finite()
            || start.checked_add(mixed.len() / self.channels).is_none()
        {
            return false;
        }
        if volume == 0.0 {
            return true;
        }
        if self.half == 0 {
            let from = start as i128 + offset as i64 as i128 - first as i128;
            let skip = (-from).clamp(0, (mixed.len() / self.channels) as i128) as usize;
            let read = from.clamp(0, (samples.len() / self.source) as i128) as usize;
            let input = &samples[read * self.source..];
            let (before, rest) = mixed.split_at_mut(skip * self.channels);
            let frames = (input.len() / self.source).min(rest.len() / self.channels);
            let (output, after) = rest.split_at_mut(frames * self.channels);
            for sample in before.iter_mut().chain(after) {
                *sample += 0.0 * volume;
            }
            if self.source == self.channels {
                for (to, &v) in output.iter_mut().zip(input) {
                    *to += v * volume;
                }
            } else {
                for (to, v) in output.chunks_exact_mut(self.channels).zip(input.chunks_exact(self.source)) {
                    self.emit(to, v[0], v[self.source - 1], volume);
                }
            }
            return true;
        }
        let width = 2 * self.half;
        for (i, to) in mixed.chunks_exact_mut(self.channels).enumerate() {
            let place = (((start + i) as f64) * self.step + offset).max(0.0);
            let phase = place.fract() * PHASES as f64;
            let row = phase as usize;
            let blend = (phase - row as f64) as f32;
            let a = &self.weights[row * width..(row + 1) * width];
            let b = &self.weights[(row + 1) * width..(row + 2) * width];
            let from = (place as i64 as i128) - first as i128 + 1 - self.half as i128;
            let count = (samples.len() / self.source) as i128;
            let lo = (-from).clamp(0, width as i128) as usize;
            let hi = (count - from).clamp(0, width as i128) as usize;
            let mut left = 0.0;
            let mut right = 0.0;
            if lo < hi {
                let index = (from + lo as i128) as usize * self.source;
                let data = &samples[index..index + (hi - lo) * self.source];
                let weights = a[lo..hi].iter().zip(&b[lo..hi]);
                if self.source == 2 {
                    for (pair, (&near, &far)) in data.as_chunks::<2>().0.iter().zip(weights) {
                        let w = near + (far - near) * blend;
                        left += pair[0] * w;
                        right += pair[1] * w;
                    }
                } else {
                    for (&sample, (&near, &far)) in data.iter().zip(weights) {
                        left += sample * (near + (far - near) * blend);
                    }
                    right = left;
                }
            }
            self.emit(to, left, right, volume);
        }
        true
    }

    fn emit(&self, to: &mut [f32], left: f32, right: f32, volume: f32) {
        if self.channels == 2 {
            to[0] += left * volume;
            to[1] += right * volume;
        } else {
            let v = if self.source == 2 { (left + right) * 0.5f32.sqrt() } else { left };
            to[0] += v * volume;
        }
    }
}

mod movie;
pub use movie::{Clip, MovieBlock};
