use crate::{maximum, minimum};
use std::ops::Range;

pub const SAMPLE_RATE: u32 = 16_000;
const RATE: f64 = SAMPLE_RATE as f64;

#[derive(Clone, Debug, PartialEq)]
pub struct AudioWindow {
    range: Range<f64>,
    origin: f64,
    sample_range: Range<usize>,
}

impl AudioWindow {
    pub fn new(range: Range<f64>, origin: Option<f64>) -> Option<Self> {
        let origin = origin.unwrap_or(range.start);
        if !(origin >= 0.0
            && range.start >= origin
            && range.start < range.end
            && range.end - origin <= 91.0)
        {
            return None;
        }
        let first = ((range.start - origin) * RATE).round() as usize;
        let end = ((range.end - origin) * RATE).round() as usize;
        (first < end).then_some(Self {
            range,
            origin,
            sample_range: first..end,
        })
    }

    pub fn range(&self) -> Range<f64> {
        self.range.clone()
    }

    pub fn origin(&self) -> f64 {
        self.origin
    }

    pub fn sample_range(&self) -> Range<usize> {
        self.sample_range.clone()
    }

    pub fn seek_seconds(&self) -> Option<f64> {
        (self.range.start > 0.2).then_some(self.range.start - 0.2)
    }

    pub fn segment(&self, start: f64, end: f64) -> Option<Self> {
        if !(start <= end && end > self.range.start && start < self.range.end) {
            return None;
        }
        let lower = maximum(self.range.start, start - 1.0);
        let upper = minimum(self.range.end, end + 1.0);
        Self::new(lower..upper, Some(self.origin))
    }
}

#[derive(Clone, Debug, Default)]
pub struct Pcm {
    first_sample: i64,
    input_rate: u32,
    channels: usize,
    origin: f64,
    received: i64,
    output_index: i64,
    partial_sum: i64,
    partial_count: i64,
}

#[derive(Clone, Copy, Debug)]
pub struct PcmBlock<'a> {
    pub data: &'a [u8],
    pub channels: usize,
    pub sample_count: usize,
    pub sample_rate: u32,
    pub pts: f64,
}

impl Pcm {
    pub fn new(window: Option<&AudioWindow>) -> Self {
        Self {
            first_sample: window.map_or(0, |window| window.sample_range.start as i64),
            ..Self::default()
        }
    }

    pub fn mix(&mut self, block: PcmBlock<'_>, start: f64, samples: &mut [f32]) -> bool {
        let PcmBlock {
            data,
            channels,
            sample_count,
            sample_rate,
            pts,
        } = block;
        if !pts.is_finite()
            || !start.is_finite()
            || (pts - start).abs() >= 1e9
            || !(1..=8).contains(&channels)
            || !(8000..=192_000).contains(&sample_rate)
            || !(1..=262_144).contains(&sample_count)
            || data.len() != sample_count * channels * 2
        {
            return false;
        }
        let Ok(length) = i64::try_from(samples.len()) else {
            return false;
        };
        let Some(output_limit) = self.first_sample.checked_add(length) else {
            return false;
        };
        let inputs_per_output = f64::from(sample_rate) / RATE;
        let offset = (pts - start) * RATE;
        if self.input_rate != sample_rate
            || self.channels != channels
            || ((offset - self.origin) * inputs_per_output - self.received as f64).abs() > 0.5
        {
            self.input_rate = sample_rate;
            self.channels = channels;
            self.origin = offset;
            self.received = 0;
            self.output_index = self.first_sample.max(offset.round() as i64);
            self.partial_sum = 0;
            self.partial_count = 0;
        }

        let base = self.received;
        let Some(received) = base.checked_add(sample_count as i64) else {
            return false;
        };
        self.received = received;
        let end =
            output_limit.min((self.origin + received as f64 / inputs_per_output).round() as i64);
        let first = self.output_index;
        let (input, _) = data.as_chunks::<2>();
        if inputs_per_output < 1.0 {
            for index in 0..sample_count {
                if self.output_index >= end {
                    break;
                }
                let next = end.min(
                    (self.origin + (base + index as i64 + 1) as f64 / inputs_per_output).round()
                        as i64,
                );
                if self.output_index < next {
                    let value = sum(&input[index * channels..(index + 1) * channels]) as f32
                        / (channels * 32768) as f32;
                    samples[(self.output_index - self.first_sample) as usize
                        ..(next - self.first_sample) as usize]
                        .fill(value);
                    self.output_index = next;
                }
            }
        } else if sample_rate == 44_100
            && self.origin.fract() == 0.0
            && self.output_index.abs_diff(self.origin as i64) <= 1 << 28
            && output_limit.abs_diff(self.origin as i64) <= 1 << 28
        {
            let origin = self.origin as i64;
            self.downsample(input, samples, end, 0, |index| {
                frames_at_44100(index - origin)
            });
        } else if let Some(shift) = whole_shift(inputs_per_output, self.origin) {
            let step = inputs_per_output as i64;
            self.downsample(input, samples, end, step as usize, |index| {
                index * step - shift
            });
        } else {
            let origin = self.origin;
            self.downsample(input, samples, end, 0, |index| {
                rounded_frame((index as f64 - origin) * inputs_per_output)
            });
        }
        first < end
    }

    fn downsample(
        &mut self,
        input: &[[u8; 2]],
        samples: &mut [f32],
        end: i64,
        step: usize,
        boundary: impl Fn(i64) -> i64,
    ) {
        let output_limit = self.first_sample + samples.len() as i64;
        if self.output_index >= output_limit {
            return;
        }
        let channels = self.channels;
        let sample_count = (input.len() / channels) as i64;
        let base = self.received - sample_count;
        let mut lower = (boundary(self.output_index) - base).max(0);
        let whole = match step * channels {
            1 => Some(whole::<1> as fn(&[[u8; 2]], &mut [f32])),
            2 => Some(whole::<2> as _),
            3 => Some(whole::<3> as _),
            4 => Some(whole::<4> as _),
            6 => Some(whole::<6> as _),
            12 => Some(whole::<12> as _),
            _ => None,
        };
        while self.output_index < output_limit && lower < sample_count {
            if let Some(whole) = whole
                && self.partial_count == 0
                && boundary(self.output_index) - base == lower
            {
                let count = ((sample_count - lower) / step as i64).min(end - self.output_index);
                if count > 0 {
                    let taken = lower as usize * channels
                        ..(lower + count * step as i64) as usize * channels;
                    let first = (self.output_index - self.first_sample) as usize;
                    whole(&input[taken], &mut samples[first..first + count as usize]);
                    self.output_index += count;
                    lower += count * step as i64;
                    continue;
                }
            }
            let upper = boundary(self.output_index + 1) - base;
            let limit = upper.min(sample_count).max(lower);
            self.partial_sum += sum(&input[lower as usize * channels..limit as usize * channels]);
            self.partial_count += (limit - lower) * channels as i64;
            if self.output_index < end {
                samples[(self.output_index - self.first_sample) as usize] =
                    self.partial_sum as f32 / (self.partial_count * 32768) as f32;
            }
            if upper > sample_count {
                break;
            }
            self.output_index += 1;
            self.partial_sum = 0;
            self.partial_count = 0;
            lower = upper.max(0);
        }
    }
}

#[inline]
fn rounded_frame(position: f64) -> i64 {
    let whole = position as i64;
    let fraction = position - whole as f64;
    whole + i64::from(fraction >= 0.5) - i64::from(fraction <= -0.5)
}

#[inline]
fn frames_at_44100(sample: i64) -> i64 {
    let numerator = sample * 441;
    (numerator + if numerator >= 0 { 80 } else { -80 }) / 160
}

fn whole_shift(step: f64, origin: f64) -> Option<i64> {
    let shift = origin * step;
    let settled = origin.fract() == 0.0
        || origin.abs() <= f64::from(1 << 28) && (shift - shift.floor() - 0.5).abs() > 0.001;
    (step.fract() == 0.0 && settled).then(|| shift.round() as i64)
}

fn whole<const VALUES: usize>(input: &[[u8; 2]], samples: &mut [f32]) {
    for (sample, values) in samples.iter_mut().zip(input.as_chunks::<VALUES>().0) {
        let sum: i32 = values
            .iter()
            .map(|&bytes| i32::from(i16::from_le_bytes(bytes)))
            .sum();
        *sample = sum as f32 / (VALUES * 32768) as f32;
    }
}

fn sum(input: &[[u8; 2]]) -> i64 {
    let decode = |&bytes| i64::from(i16::from_le_bytes(bytes));
    match input {
        [a] => decode(a),
        [a, b] => decode(a) + decode(b),
        [a, b, c] => decode(a) + decode(b) + decode(c),
        _ => input.iter().map(decode).sum(),
    }
}

#[cfg(test)]
mod tests {
    use super::{Pcm, PcmBlock, frames_at_44100, rounded_frame};

    #[test]
    fn rational_grid_has_the_same_half_sample_boundaries() {
        let rate = 44100.0 / 16000.0;
        for start in [
            -(1 << 28),
            -1_000_000,
            -160,
            0,
            160,
            1_000_000,
            (1 << 28) - 640,
        ] {
            for index in start..start + 640 {
                assert_eq!(
                    frames_at_44100(index),
                    (index as f64 * rate).round() as i64,
                    "{index}"
                );
            }
        }
    }

    #[test]
    fn rounding_is_exact_around_ties() {
        for whole in [-4_000_000, -100, -1, 0, 1, 100, 4_000_000] {
            let half = f64::from(whole) + 0.5;
            for position in [half.next_down(), half, half.next_up()] {
                assert_eq!(rounded_frame(position), position.round() as i64);
            }
        }
    }

    #[test]
    fn a_rejected_block_preserves_the_partial_sample() {
        let mut pcm = Pcm::new(None);
        let mut samples = [0.0];
        let first = PcmBlock {
            data: &[0, 64],
            channels: 1,
            sample_count: 1,
            sample_rate: 48000,
            pts: 0.0,
        };
        assert!(!pcm.mix(first, 0.0, &mut samples));
        let next = PcmBlock {
            pts: 1.0 / 48000.0,
            ..first
        };
        assert!(!pcm.mix(PcmBlock { data: &[0], ..next }, 0.0, &mut samples));
        assert!(pcm.mix(
            PcmBlock {
                data: &[0, 128, 0, 128],
                sample_count: 2,
                ..next
            },
            0.0,
            &mut samples
        ));
        assert_eq!(samples, [-0.5]);
    }
}
