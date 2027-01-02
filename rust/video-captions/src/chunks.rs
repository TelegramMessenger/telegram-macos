use crate::{CaptionWord, SAMPLE_RATE, maximum, minimum};
use std::ops::Range;

const LENGTH: f64 = 30.0;
const CUT_SEARCH: f64 = 2.0;
const OVERLAP: f64 = 1.5;
const MINIMUM_LAST_LENGTH: f64 = 5.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Chunks {
    duration: f64,
    count: usize,
}

impl Chunks {
    pub fn new(duration: f64) -> Self {
        let duration = if duration.is_finite() {
            maximum(0.0, duration)
        } else {
            0.0
        };
        let count = (((duration - MINIMUM_LAST_LENGTH) / LENGTH).ceil() as usize).max(1);
        Self { duration, count }
    }

    pub fn duration(self) -> f64 {
        self.duration
    }

    pub fn count(self) -> usize {
        self.count
    }

    pub fn index(self, time: f64) -> usize {
        if time.is_finite() {
            ((time / LENGTH) as usize).min(self.count - 1)
        } else {
            0
        }
    }

    pub fn boundary(self, index: i64) -> f64 {
        if index <= 0 {
            0.0
        } else if index as u64 >= self.count as u64 {
            self.duration
        } else {
            index as f64 * LENGTH
        }
    }

    pub fn audio_range(self, index: i64) -> Range<f64> {
        let margin = CUT_SEARCH + OVERLAP;
        let lower = if index <= 0 {
            0.0
        } else {
            maximum(0.0, self.boundary(index) - margin)
        };
        let upper = if index >= 0 && index as u64 >= (self.count - 1) as u64 {
            self.duration
        } else {
            minimum(self.duration, self.boundary(index + 1) + margin)
        };
        lower..maximum(lower, upper)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Recognition<'a> {
    pub samples: &'a [f32],
    pub start: f64,
}

pub fn cut(boundary: f64, samples: &[f32], start: f64, sample_rate: f64) -> f64 {
    if !boundary.is_finite()
        || !start.is_finite()
        || !sample_rate.is_finite()
        || sample_rate < 100.0
    {
        return boundary;
    }
    let window = (0.1 * sample_rate) as usize;
    let step = (0.01 * sample_rate) as usize;
    let first =
        (((boundary - CUT_SEARCH - start) * sample_rate).round() as usize).min(samples.len());
    let last =
        (((boundary + CUT_SEARCH - start) * sample_rate).round() as usize).min(samples.len());
    if last.saturating_sub(first) < window || step == 0 {
        return boundary;
    }

    let count = (last - first - window) / step + 1;
    let mut best_energy = f32::MAX;
    let mut best_middle = boundary;
    let mut check = |position: usize, energy: f32| {
        let middle = start + (position as f64 + window as f64 / 2.0) / sample_rate;
        if energy < best_energy
            || (energy == best_energy && (middle - boundary).abs() < (best_middle - boundary).abs())
        {
            best_energy = energy;
            best_middle = middle;
        }
    };
    const OVERLAPPING: usize = 10;
    let covered = OVERLAPPING * step;
    if count >= OVERLAPPING && window >= covered {
        let tail = window - covered;
        let mut totals = [0.0f32; OVERLAPPING];
        for (index, group) in samples[first..last - tail].chunks_exact(step).enumerate() {
            for &value in group {
                let square = value * value;
                for total in &mut totals {
                    *total += square;
                }
            }
            if index + 1 >= OVERLAPPING {
                let position = first + (index + 1 - OVERLAPPING) * step;
                let mut energy = totals[0];
                for &value in &samples[position + covered..position + window] {
                    energy += value * value;
                }
                check(position, energy);
            }
            totals.rotate_left(1);
            totals[OVERLAPPING - 1] = 0.0;
        }
        return best_middle;
    }
    let parallel = count / 4 * 4;
    for index in (0..parallel).step_by(4) {
        let position = first + index * step;
        let windows: [&[f32]; 4] =
            std::array::from_fn(|lane| &samples[position + lane * step..][..window]);
        let mut totals = [0.0f32; 4];
        for (((&a, &b), &c), &d) in windows[0]
            .iter()
            .zip(windows[1])
            .zip(windows[2])
            .zip(windows[3])
        {
            totals[0] += a * a;
            totals[1] += b * b;
            totals[2] += c * c;
            totals[3] += d * d;
        }
        for (lane, energy) in totals.into_iter().enumerate() {
            check(position + lane * step, energy);
        }
    }
    for index in parallel..count {
        let position = first + index * step;
        let energy = samples[position..position + window]
            .iter()
            .fold(0.0f32, |sum, &value| sum + value * value);
        check(position, energy);
    }
    best_middle
}

pub fn cut_window(boundary: f64, len: usize, start: f64, sample_rate: f64) -> Option<Range<usize>> {
    if !boundary.is_finite()
        || !start.is_finite()
        || !sample_rate.is_finite()
        || sample_rate < 100.0
    {
        return None;
    }
    let window = (0.1 * sample_rate) as usize;
    let step = (0.01 * sample_rate) as usize;
    let first = (((boundary - CUT_SEARCH - start) * sample_rate).round() as usize).min(len);
    let last = (((boundary + CUT_SEARCH - start) * sample_rate).round() as usize).min(len);
    (last.saturating_sub(first) >= window && step > 0).then_some(first..last)
}

pub fn cut_ne_bytes(
    boundary: f64,
    sample_bytes: &[u8],
    offset: usize,
    start: f64,
    sample_rate: f64,
) -> f64 {
    let (chunks, []) = sample_bytes.as_chunks::<4>() else {
        return boundary;
    };
    if !boundary.is_finite()
        || !start.is_finite()
        || !sample_rate.is_finite()
        || sample_rate < 100.0
    {
        return boundary;
    }
    let window = (0.1 * sample_rate) as usize;
    let step = (0.01 * sample_rate) as usize;
    if chunks.len() < window || step == 0 {
        return boundary;
    }
    let count = (chunks.len() - window) / step + 1;
    let mut best_energy = f32::MAX;
    let mut best_middle = boundary;
    let mut check = |position: usize, energy: f32| {
        let middle = start + (position as f64 + window as f64 / 2.0) / sample_rate;
        if energy < best_energy
            || (energy == best_energy && (middle - boundary).abs() < (best_middle - boundary).abs())
        {
            best_energy = energy;
            best_middle = middle;
        }
    };
    const OVERLAPPING: usize = 10;
    let covered = OVERLAPPING * step;
    if count >= OVERLAPPING && window >= covered {
        let tail = window - covered;
        let mut totals = [0.0f32; OVERLAPPING];
        for (index, group) in chunks[..chunks.len() - tail].chunks_exact(step).enumerate() {
            let [mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9] =
                totals;
            for &bytes in group {
                let value = f32::from_ne_bytes(bytes);
                let square = value * value;
                s0 += square;
                s1 += square;
                s2 += square;
                s3 += square;
                s4 += square;
                s5 += square;
                s6 += square;
                s7 += square;
                s8 += square;
                s9 += square;
            }
            if index + 1 >= OVERLAPPING {
                let at = (index + 1 - OVERLAPPING) * step;
                let mut energy = s0;
                if tail != 0 {
                    for &bytes in &chunks[at + covered..at + window] {
                        let value = f32::from_ne_bytes(bytes);
                        energy += value * value;
                    }
                }
                check(offset + at, energy);
            }
            totals = [s1, s2, s3, s4, s5, s6, s7, s8, s9, 0.0];
        }
        return best_middle;
    }
    let parallel = count / 4 * 4;
    for index in (0..parallel).step_by(4) {
        let at = index * step;
        let windows: [&[[u8; 4]]; 4] =
            std::array::from_fn(|lane| &chunks[at + lane * step..][..window]);
        let mut totals = [0.0f32; 4];
        for (((&a, &b), &c), &d) in windows[0]
            .iter()
            .zip(windows[1])
            .zip(windows[2])
            .zip(windows[3])
        {
            let a = f32::from_ne_bytes(a);
            let b = f32::from_ne_bytes(b);
            let c = f32::from_ne_bytes(c);
            let d = f32::from_ne_bytes(d);
            totals[0] += a * a;
            totals[1] += b * b;
            totals[2] += c * c;
            totals[3] += d * d;
        }
        for (lane, energy) in totals.into_iter().enumerate() {
            check(offset + at + lane * step, energy);
        }
    }
    for index in parallel..count {
        let at = index * step;
        let energy = chunks[at..at + window]
            .iter()
            .fold(0.0f32, |sum, &bytes| {
                let value = f32::from_ne_bytes(bytes);
                sum + value * value
            });
        check(offset + at, energy);
    }
    best_middle
}

pub fn recognized_range(
    len: usize,
    start: f64,
    lower_cut: Option<f64>,
    upper_cut: Option<f64>,
    sample_rate: f64,
) -> (Range<usize>, f64) {
    if !sample_rate.is_finite() || sample_rate <= 0.0 || !start.is_finite() {
        return (0..len, start);
    }
    let index = |time: f64| (((time - start) * sample_rate).round() as usize).min(len);
    let lower = lower_cut.map_or(0, |cut| index(cut - OVERLAP));
    let upper = upper_cut.map_or(len, |cut| index(cut + OVERLAP).max(lower));
    (lower..upper, start + lower as f64 / sample_rate)
}

pub fn recognized(
    samples: &[f32],
    start: f64,
    lower_cut: Option<f64>,
    upper_cut: Option<f64>,
    sample_rate: f64,
) -> Recognition<'_> {
    let (range, start) = recognized_range(samples.len(), start, lower_cut, upper_cut, sample_rate);
    Recognition {
        samples: &samples[range],
        start,
    }
}

pub fn kept<'a, 'text>(
    words: &'a [CaptionWord<'text>],
    lower_cut: Option<f64>,
    upper_cut: Option<f64>,
) -> impl Iterator<Item = &'a CaptionWord<'text>> {
    let half_samples = |seconds: f64| (seconds * f64::from(SAMPLE_RATE) * 2.0).round();
    let lower = lower_cut.map_or(f64::NEG_INFINITY, half_samples);
    let upper = upper_cut.map_or(f64::INFINITY, half_samples);
    words.iter().filter(move |word| {
        let middle = half_samples((word.start + word.end) / 2.0);
        lower <= middle && middle < upper
    })
}

#[cfg(test)]
mod tests {
    use super::{cut, cut_ne_bytes};

    fn ne_bytes(samples: &[f32]) -> Vec<u8> {
        samples.iter().flat_map(|s| s.to_ne_bytes()).collect()
    }

    #[test]
    fn cut_checks_complete_windows_in_order_even_after_nan() {
        for start in [500, 510, 1900, 4400] {
            let mut samples = [f32::NAN; 4507];
            samples[start..start + 100].fill(0.0);
            let expected = (start + 50) as f64 / 1000.0;
            assert_eq!(cut(2.5, &samples, 0.0, 1000.0), expected);
            assert_eq!(cut_ne_bytes(2.5, &ne_bytes(&samples), 0, 0.0, 1000.0), expected);
        }

        let mut tied = [1.0; 4000];
        tied[1450..1550].fill(0.0);
        tied[2450..2550].fill(0.0);
        assert_eq!(cut(2.0, &tied, 0.0, 1000.0), 1.5);
        assert_eq!(cut_ne_bytes(2.0, &ne_bytes(&tied), 0, 0.0, 1000.0), 1.5);
    }

    #[test]
    fn cut_includes_the_samples_beyond_ten_rounded_steps() {
        let mut samples = [1.0; 1000];
        samples[142..167].fill(0.0);
        assert_eq!(cut(2.0, &samples, 0.0, 250.0), 154.5 / 250.0);
        assert_eq!(cut_ne_bytes(2.0, &ne_bytes(&samples), 0, 0.0, 250.0), 154.5 / 250.0);
    }

    #[test]
    fn cut_ne_bytes_matches_direct_window_sums() {
        fn reference(boundary: f64, bytes: &[u8], offset: usize, start: f64, rate: f64) -> f64 {
            let (chunks, []) = bytes.as_chunks::<4>() else { return boundary };
            let window = (0.1 * rate) as usize;
            let step = (0.01 * rate) as usize;
            if chunks.len() < window || step == 0 { return boundary; }
            let count = (chunks.len() - window) / step + 1;
            let mut best_energy = f32::MAX;
            let mut best_middle = boundary;
            for index in 0..count {
                let at = index * step;
                let energy = chunks[at..at + window].iter().fold(0.0f32, |sum, &b| {
                    let v = f32::from_ne_bytes(b);
                    sum + v * v
                });
                let middle = start + ((offset + at) as f64 + window as f64 / 2.0) / rate;
                if energy < best_energy
                    || (energy == best_energy && (middle - boundary).abs() < (best_middle - boundary).abs())
                {
                    best_energy = energy;
                    best_middle = middle;
                }
            }
            best_middle
        }

        for rate in [100.0, 250.0, 1000.0, 1007.0, 16000.0] {
            let window = (0.1 * rate) as usize;
            let step = (0.01 * rate) as usize;
            for extra in [0, step / 2, step, 8 * step, 9 * step, 10 * step, 14 * step + 3] {
                let len = window + extra;
                let mut state = (len as u64).wrapping_mul(0x9e3779b97f4a7c15);
                let mut samples = Vec::with_capacity(len);
                for _ in 0..len {
                    state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
                    samples.push(((state >> 40) as f32 / 16777216.0 - 0.5) * 0.5);
                }
                if extra == 14 * step + 3 && len > window {
                    samples[window / 2] = f32::NAN;
                }
                let bytes = ne_bytes(&samples);
                let got = cut_ne_bytes(2.0, &bytes, 7, 1.5, rate);
                let expected = reference(2.0, &bytes, 7, 1.5, rate);
                assert_eq!(got.to_bits(), expected.to_bits(), "rate={rate} extra={extra}");
            }
        }
    }
}
