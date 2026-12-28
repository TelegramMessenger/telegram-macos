use crate::audio::{add, multiply, ratio, taps};
use std::sync::{Arc, Mutex, OnceLock};

const PHASES: usize = 512;
const TOGETHER: usize = 8;
const FARTHEST: f64 = (1u64 << 52) as f64;
const CACHED_FILTERS: usize = 16;

fn cached_weights(input: u32, output: u32, step: f64, reach: f64, half: usize) -> Arc<[f32]> {
    static CACHE: OnceLock<Mutex<Vec<((u32, u32), Arc<[f32]>)>>> = OnceLock::new();
    let cache = CACHE.get_or_init(|| Mutex::new(Vec::new()));
    if let Ok(entries) = cache.lock()
        && let Some((_, weights)) = entries.iter().find(|(rates, _)| *rates == (input, output))
    {
        return Arc::clone(weights);
    }
    let weights: Arc<[f32]> =
        taps(1 - half as isize, 2 * half, PHASES, 0.96 * (1.0 / step).min(1.0), reach, false).into();
    if let Ok(mut entries) = cache.lock() {
        if entries.iter().all(|(rates, _)| *rates != (input, output)) {
            if entries.len() >= CACHED_FILTERS {
                entries.remove(0);
            }
            entries.push(((input, output), Arc::clone(&weights)));
        }
    }
    weights
}

pub struct Track {
    input: u32,
    output: u32,
    source: usize,
    channels: usize,
    step: f64,
    half: usize,
    weights: Arc<[f32]>,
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
            Arc::from([])
        } else {
            cached_weights(input, output, step, reach, half)
        };
        Some(Self { input, output, source, channels, step, half, weights })
    }

    pub fn half(&self) -> usize {
        self.half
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
        for (index, block) in mixed.chunks_mut(TOGETHER * self.channels).enumerate() {
            let start = start + index * TOGETHER;
            if block.len() == TOGETHER * self.channels
                && let Some(taps) = self.taps(samples, first, start, offset)
            {
                let frames = if self.source == 2 { stereo(&taps) } else { mono(&taps) };
                for (to, [left, right]) in block.chunks_exact_mut(self.channels).zip(frames) {
                    self.emit(to, left, right, volume);
                }
                continue;
            }
            for (i, to) in block.chunks_exact_mut(self.channels).enumerate() {
                let [left, right] = self.frame(samples, first, start + i, offset);
                self.emit(to, left, right, volume);
            }
        }
        true
    }

    #[inline(always)]
    fn taps<'a>(&'a self, samples: &'a [f32], first: i64, start: usize, offset: f64) -> Option<[Taps<'a>; TOGETHER]> {
        let mut places = [0.0; TOGETHER];
        for (i, place) in places.iter_mut().enumerate() {
            *place = ((start + i) as f64) * self.step + offset;
        }
        if places[0] < 0.0 || places[TOGETHER - 1] >= FARTHEST {
            return None;
        }
        let width = 2 * self.half;
        let whole = places[0] as i64;
        let from = i128::from(whole) - i128::from(first) + 1 - self.half as i128;
        let samples = samples.get(usize::try_from(from).ok()?.checked_mul(self.source)?..)?;
        let last = (places[TOGETHER - 1] as i64 - whole) as usize;
        if samples.len() < (last + width) * self.source {
            return None;
        }
        let mut taps = [Taps::default(); TOGETHER];
        for (taps, place) in taps.iter_mut().zip(places) {
            let now = place as i64;
            let phase = (place - now as f64) * PHASES as f64;
            let row = phase as usize;
            let data = &samples[(now - whole) as usize * self.source..][..width * self.source];
            let (near, far) = self.weights[row * width..][..2 * width].split_at(width);
            *taps = Taps { data, near, far, blend: (phase - row as f64) as f32 };
        }
        Some(taps)
    }

    fn frame(&self, samples: &[f32], first: i64, index: usize, offset: f64) -> [f32; 2] {
        let width = 2 * self.half;
        let place = ((index as f64) * self.step + offset).max(0.0);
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
        [left, right]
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

#[derive(Clone, Copy, Default)]
struct Taps<'a> {
    data: &'a [f32],
    near: &'a [f32],
    far: &'a [f32],
    blend: f32,
}

impl<'a> Taps<'a> {
    #[inline(always)]
    fn rows<const DATA: usize>(taps: &[Self; TOGETHER], count: usize) -> [Row<'a, DATA>; TOGETHER] {
        let mut rows: [Row<DATA>; TOGETHER] = [(&[], &[], &[], 0.0); TOGETHER];
        for (row, Self { data, near, far, blend }) in rows.iter_mut().zip(taps) {
            *row = (&data.as_chunks().0[..count], &near.as_chunks().0[..count], &far.as_chunks().0[..count], *blend);
        }
        rows
    }

    #[inline(always)]
    fn rest<const CHANNELS: usize>(&self, mut sum: [f32; CHANNELS]) -> [f32; CHANNELS] {
        let weights = self.near.iter().zip(self.far);
        let frames = self.data.as_chunks::<CHANNELS>().0.iter().zip(weights);
        for (frame, (near, far)) in frames.skip(self.near.len() / 4 * 4) {
            let weight = near + (far - near) * self.blend;
            for channel in 0..CHANNELS {
                sum[channel] += frame[channel] * weight;
            }
        }
        sum
    }
}

type Row<'a, const DATA: usize> = (&'a [[f32; DATA]], &'a [[f32; 4]], &'a [[f32; 4]], f32);

#[inline(never)]
fn stereo(taps: &[Taps; TOGETHER]) -> [[f32; 2]; TOGETHER] {
    let count = taps[0].near.len() / 4;
    let rows = Taps::rows::<8>(taps, count);
    let mut sums = [[0.0; 4]; TOGETHER / 2];
    let mut weights = [[0.0; 4]; TOGETHER];
    for group in 0..count {
        for (weights, (_, near, far, blend)) in weights.iter_mut().zip(&rows) {
            let (near, far) = (&near[group], &far[group]);
            for i in 0..4 {
                weights[i] = near[i] + (far[i] - near[i]) * blend;
            }
        }
        let pairs = rows.as_chunks::<2>().0.iter().zip(weights.as_chunks::<2>().0);
        for (sum, ([a, b], [near, far])) in sums.iter_mut().zip(pairs) {
            for (a, b) in weighed(&a.0[group], *near).iter().zip(&weighed(&b.0[group], *far)) {
                *sum = add(*sum, [a[0], a[1], b[0], b[1]]);
                *sum = add(*sum, [a[2], a[3], b[2], b[3]]);
            }
        }
    }
    let mut frames = [[0.0; 2]; TOGETHER];
    for ((frame, sum), taps) in frames.iter_mut().zip(sums.as_flattened().as_chunks::<2>().0).zip(taps) {
        *frame = taps.rest(*sum);
    }
    frames
}

#[inline(always)]
fn weighed([a, b, c, d, e, f, g, h]: &[f32; 8], [w, x, y, z]: [f32; 4]) -> [[f32; 4]; 2] {
    [multiply([*a, *b, *c, *d], [w, w, x, x]), multiply([*e, *f, *g, *h], [y, y, z, z])]
}

#[inline(never)]
fn mono(taps: &[Taps; TOGETHER]) -> [[f32; 2]; TOGETHER] {
    let count = taps[0].near.len() / 4;
    let rows = Taps::rows::<4>(taps, count);
    let mut sums = [0.0; TOGETHER];
    let mut products = [[0.0; 4]; TOGETHER];
    for group in 0..count {
        for (products, (data, near, far, blend)) in products.iter_mut().zip(&rows) {
            let (data, near, far) = (&data[group], &near[group], &far[group]);
            for i in 0..4 {
                products[i] = data[i] * (near[i] + (far[i] - near[i]) * blend);
            }
        }
        for i in 0..4 {
            for (sum, products) in sums.iter_mut().zip(&products) {
                *sum += products[i];
            }
        }
    }
    let mut frames = [[0.0; 2]; TOGETHER];
    for ((frame, sum), taps) in frames.iter_mut().zip(sums).zip(taps) {
        let [sum] = taps.rest([sum]);
        *frame = [sum; 2];
    }
    frames
}

mod movie;
pub use movie::{Clip, MovieBlock};

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shares_filter_table_only_for_matching_sample_rates() {
        let first = Track::new(44100, 48000, 2, 2).unwrap();
        let second = Track::new(44100, 48000, 1, 2).unwrap();
        let other = Track::new(96000, 48000, 2, 2).unwrap();
        assert!(Arc::ptr_eq(&first.weights, &second.weights));
        assert!(!Arc::ptr_eq(&first.weights, &other.weights));
        assert_ne!(first.weights.as_ref(), other.weights.as_ref());
    }
}
