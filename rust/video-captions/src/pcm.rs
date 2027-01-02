use crate::{maximum, minimum};
use std::ops::Range;

pub const SAMPLE_RATE: u32 = 16_000;
const RATE: f64 = SAMPLE_RATE as f64;
const PART: usize = 256;
const FRAME: u32 = 1 << 23;
const WHOLE: f64 = FRAME as f64;
const DOUBT: u32 = 256;
const MOST_NEAR: i64 = 1 << 31;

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
        if sample_rate == 8000
            && channels == 1
            && self.origin.fract() == 0.0
            && first == self.origin as i64 + base * 2
            && end - first == 2 * sample_count as i64
        {
            let start = (first - self.first_sample) as usize;
            for (pair, &bytes) in samples[start..].as_chunks_mut::<2>().0.iter_mut().zip(input) {
                *pair = [f32::from(i16::from_le_bytes(bytes)) / 32768.0; 2];
            }
            self.output_index = end;
        } else if inputs_per_output < 1.0 {
            for index in 0..sample_count {
                #[cfg(test)]
                SINGLE_STEPS.set(SINGLE_STEPS.get() + 1);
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
            self.downsample(input, samples, end, 0, |index| frames_at_44100(index - origin));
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

    pub fn mix_slice(
        &mut self,
        block: PcmBlock<'_>,
        start: f64,
        total_samples: usize,
        scratch: &mut Vec<f32>,
    ) -> Option<(usize, usize)> {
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
            return None;
        }
        let length = i64::try_from(total_samples).ok()?;
        let output_limit = self.first_sample.checked_add(length)?;
        let inputs_per_output = f64::from(sample_rate) / RATE;
        let offset = (pts - start) * RATE;
        let resets = self.input_rate != sample_rate
            || self.channels != channels
            || ((offset - self.origin) * inputs_per_output - self.received as f64).abs() > 0.5;
        let (first, origin, base) = if resets {
            (self.first_sample.max(offset.round() as i64), offset, 0i64)
        } else {
            (self.output_index, self.origin, self.received)
        };
        let received = base.checked_add(sample_count as i64)?;
        let end = output_limit.min((origin + received as f64 / inputs_per_output).round() as i64);
        let written = (end - first).max(0) as usize;
        let extra = usize::from(end < output_limit && first <= output_limit);
        let needed = written.saturating_add(extra);
        scratch.resize(needed, 0.0);
        let saved_first = self.first_sample;
        self.first_sample = first;
        let changed = self.mix(block, start, &mut scratch[..needed]);
        self.first_sample = saved_first;
        changed.then_some(((first - saved_first) as usize, written))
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
        let direct = match step * channels {
            1 => Some(whole::<1> as fn(&[[u8; 2]], &mut [f32])),
            2 => Some(whole::<2> as _),
            3 => Some(whole::<3> as _),
            _ => None,
        };
        if let Some(direct) = direct {
            while self.output_index < output_limit && lower < sample_count {
                if self.partial_count == 0 && boundary(self.output_index) - base == lower {
                    let count = ((sample_count - lower) / step as i64).min(end - self.output_index);
                    if count > 0 {
                        let taken = lower as usize * channels
                            ..(lower + count * step as i64) as usize * channels;
                        let first = (self.output_index - self.first_sample) as usize;
                        direct(&input[taken], &mut samples[first..first + count as usize]);
                        self.output_index += count;
                        lower += count * step as i64;
                        continue;
                    }
                }
                let next = self.output_index + 1;
                lower = self.samples_one_by_one(input, samples, end, next, lower, &boundary);
            }
            return;
        }
        let whole_samples = match self.input_rate / SAMPLE_RATE {
            1 => Self::whole_samples::<1>,
            2 => Self::whole_samples::<2>,
            3 => Self::whole_samples::<3>,
            5 => Self::whole_samples::<5>,
            6 => Self::whole_samples::<6>,
            11 => Self::whole_samples::<11>,
            12 => Self::whole_samples::<12>,
            _ => {
                self.samples_one_by_one(input, samples, end, output_limit, lower, &boundary);
                return;
            }
        };
        while self.output_index < output_limit && lower < sample_count {
            #[cfg(test)]
            SINGLE_STEPS.set(SINGLE_STEPS.get() + 1);
            let next = self.output_index + 1;
            lower = self.samples_one_by_one(input, samples, end, next, lower, &boundary);
            if self.input_rate == 24000 && channels == 1 && self.origin.fract() == 0.0 {
                let pairs = ((end - self.output_index) / 2).min((sample_count - lower) / 3);
                if pairs > 0 {
                    let first = (self.output_index - self.first_sample) as usize;
                    let out = &mut samples[first..first + 2 * pairs as usize];
                    let groups = input[lower as usize..].as_chunks::<3>().0;
                    let long_first = (self.output_index - self.origin as i64) % 2 == 0;
                    for (dst, group) in out.as_chunks_mut::<2>().0.iter_mut().zip(groups) {
                        let [a, b, c] = group.map(|bytes| f32::from(i16::from_le_bytes(bytes)));
                        *dst = if long_first {
                            [(a + b) / 65536.0, c / 32768.0]
                        } else {
                            [a / 32768.0, (b + c) / 65536.0]
                        };
                    }
                    self.output_index += 2 * pairs;
                    lower += 3 * pairs;
                }
            } else {
                lower = whole_samples(self, input, samples, end, lower, &boundary);
            }
        }
    }

    #[inline(always)]
    fn samples_one_by_one(
        &mut self,
        input: &[[u8; 2]],
        samples: &mut [f32],
        end: i64,
        output_limit: i64,
        mut lower: i64,
        boundary: impl Fn(i64) -> i64,
    ) -> i64 {
        let channels = self.channels;
        let sample_count = (input.len() / channels) as i64;
        let base = self.received - sample_count;
        while self.output_index < output_limit && lower < sample_count {
            let upper = boundary(self.output_index + 1) - base;
            let limit = upper.min(sample_count).max(lower);
            self.partial_sum += sum(&input[lower as usize * channels..limit as usize * channels]);
            self.partial_count += (limit - lower) * channels as i64;
            if self.output_index < end {
                samples[(self.output_index - self.first_sample) as usize] =
                    self.partial_sum as f32 / (self.partial_count * 32768) as f32;
            }
            if upper > sample_count {
                return sample_count;
            }
            self.output_index += 1;
            self.partial_sum = 0;
            self.partial_count = 0;
            lower = upper.max(0);
        }
        lower
    }

    fn whole_samples<const SIZE: usize>(
        &mut self,
        input: &[[u8; 2]],
        samples: &mut [f32],
        end: i64,
        mut lower: i64,
        boundary: &dyn Fn(i64) -> i64,
    ) -> i64 {
        let channels = self.channels;
        let sample_count = (input.len() / channels) as i64;
        let base = self.received - sample_count;
        if self.received >= MOST_NEAR || sample_count - lower < 32 {
            return lower;
        }
        let inputs_per_output = f64::from(self.input_rate) / RATE;
        let step = (inputs_per_output * WHOLE).round() as u32;
        let scale = (channels * 32768) as f32;
        let mut frames = [0; PART + 16];
        let mut ends = [0; PART + 1];
        let mut totals = [0; PART];
        while self.output_index < end && lower < sample_count {
            let part = &input[lower as usize * channels..];
            let length = PART.min(part.len() / channels);
            mix_frames(part, channels, &mut frames[..length]);
            let samples = &mut samples[(self.output_index - self.first_sample) as usize
                ..(end - self.first_sample) as usize];
            let next = (self.output_index + 1) as f64 - self.origin;
            let position = next * inputs_per_output - (base + lower) as f64;
            let place = ((position + 0.5) * WHOLE) as u32;
            let made;
            if step == FRAME * SIZE as u32 && place / FRAME == SIZE as u32 && !is_near_half(place) {
                made = samples.len().min(length / SIZE);
                ends[made] = (made * SIZE) as u32;
                let scale = SIZE as f32 * scale;
                for (sample, frames) in samples[..made].iter_mut().zip(frames.as_chunks::<SIZE>().0)
                {
                    *sample = frames.iter().sum::<i32>() as f32 / scale;
                }
            } else {
                let after = length as u32 * FRAME;
                made = samples
                    .len()
                    .min(after.saturating_sub(place).div_ceil(step) as usize);
                let mut place = place;
                let mut index = self.output_index + 1;
                for ends in ends[1..=made].chunks_mut(32) {
                    let first = place;
                    let mut has_near_half = false;
                    for end in &mut *ends {
                        *end = place / FRAME;
                        has_near_half |= is_near_half(place);
                        place = place.wrapping_add(step);
                    }
                    if has_near_half {
                        place = first;
                        for (index, end) in (index..).zip(&mut *ends) {
                            if is_near_half(place) {
                                #[cfg(test)]
                                SINGLE_STEPS.set(SINGLE_STEPS.get() + 1);
                                *end = (boundary(index) - base - lower) as u32;
                            }
                            place = place.wrapping_add(step);
                        }
                    }
                    index += ends.len() as i64;
                }
                let pairs = ends[..=made].windows(2);
                let mut is_even = true;
                for pair in pairs.clone() {
                    is_even &= pair[1].wrapping_sub(pair[0]).wrapping_sub(SIZE as u32) <= 1;
                }
                if !is_even {
                    break;
                }
                for (total, pair) in totals[..made].iter_mut().zip(pairs.clone()) {
                    let frames = &frames[pair[0] as usize % PART..][..SIZE + 1];
                    let is_longer = (pair[1] - pair[0] - SIZE as u32) as i32;
                    *total = frames[..SIZE].iter().sum::<i32>() + frames[SIZE] * is_longer;
                }
                for ((sample, total), pair) in samples[..made].iter_mut().zip(&totals).zip(pairs) {
                    *sample = *total as f32 / ((pair[1] - pair[0]) as i32 as f32 * scale);
                }
            }
            if made == 0 {
                break;
            }
            self.output_index += made as i64;
            lower += i64::from(ends[made]);
        }
        lower
    }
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

fn mix_frames(input: &[[u8; 2]], channels: usize, frames: &mut [i32]) {
    match channels {
        1 => mix_channels::<1>(input, frames),
        2 => mix_channels::<2>(input, frames),
        6 => mix_channels::<6>(input, frames),
        _ => {
            for (frame, input) in frames.iter_mut().zip(input.chunks_exact(channels)) {
                *frame = input
                    .iter()
                    .map(|&bytes| i32::from(i16::from_le_bytes(bytes)))
                    .sum();
            }
        }
    }
}

fn mix_channels<const CHANNELS: usize>(input: &[[u8; 2]], frames: &mut [i32]) {
    for (frame, input) in frames.iter_mut().zip(input.as_chunks::<CHANNELS>().0) {
        *frame = input
            .iter()
            .map(|&bytes| i32::from(i16::from_le_bytes(bytes)))
            .sum();
    }
}

#[inline]
fn is_near_half(place: u32) -> bool {
    place.wrapping_add(DOUBT) % FRAME < 2 * DOUBT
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
thread_local! {
    static SINGLE_STEPS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

#[cfg(test)]
mod tests {
    use super::{Pcm, PcmBlock, RATE, frames_at_44100, rounded_frame};

    fn below(state: &mut u64, limit: usize) -> usize {
        *state = state
            .wrapping_mul(0x5851_f42d_4c95_7f2d)
            .wrapping_add(0x1405_7b7e_f767_814f);
        ((*state >> 33) % limit as u64) as usize
    }

    fn plain_samples(input: &[i16], rate: f64, channels: usize, origin: f64, samples: &mut [f32]) {
        let frames = (input.len() / channels) as i64;
        let boundary = |index: i64| ((index as f64 - origin) * rate).round() as i64;
        let first = origin.round() as i64;
        let end = (origin + frames as f64 / rate).round() as i64;
        for index in first.max(0)..end.min(samples.len() as i64) {
            let lower = boundary(index).max(0);
            let upper = boundary(index + 1).min(frames);
            if lower >= frames {
                break;
            }
            let part = &input[lower as usize * channels..upper.max(lower) as usize * channels];
            let sum: i64 = part.iter().map(|&sample| i64::from(sample)).sum();
            samples[index as usize] = sum as f32 / (part.len() * 32768) as f32;
        }
    }

    #[test]
    fn whole_samples_are_the_plain_ones() {
        const RATES: [u32; 16] = [
            16000, 16001, 22050, 24000, 31999, 32000, 44100, 47999, 48000, 64000, 88200, 95999,
            96000, 176_400, 191_999, 192_000,
        ];
        let mut state = 7;
        for turn in 0..800 {
            let rate = RATES[turn % RATES.len()];
            let ratio = f64::from(rate) / RATE;
            let channels = 1 + below(&mut state, 8);
            let count = 1 + below(&mut state, 9000);
            let input: Vec<i16> = (0..count * channels)
                .map(|_| (below(&mut state, 65536) as u16).cast_signed())
                .collect();
            let bytes: Vec<u8> = input
                .iter()
                .flat_map(|sample| sample.to_le_bytes())
                .collect();
            let start = [0.0, 10.0, 3600.0, 1e6][below(&mut state, 4)];
            let shift = match turn / RATES.len() % 5 {
                0 => 0.0,
                1 => (below(&mut state, 9) * 1024) as f64 / f64::from(rate),
                2 => (below(&mut state, 400) as f64 - 200.0) / 16000.0,
                3 => (below(&mut state, 64) as f64 + 0.5) / f64::from(rate),
                _ => below(&mut state, 1 << 20) as f64 * 1e-8,
            };
            let mut samples = vec![-2.0; 1 + below(&mut state, 9000)];
            let mut expected = samples.clone();
            let origin = (start + shift - start) * RATE;
            plain_samples(&input, ratio, channels, origin, &mut expected);
            let mut pcm = Pcm::new(None);
            let mut from = 0;
            while from < count {
                let length = (1 + below(&mut state, 3000)).min(count - from);
                let block = PcmBlock {
                    data: &bytes[from * channels * 2..][..length * channels * 2],
                    channels,
                    sample_count: length,
                    sample_rate: rate,
                    pts: start + shift + from as f64 / f64::from(rate),
                };
                pcm.mix(block, start, &mut samples);
                from += length;
            }
            let bits = |samples: &[f32]| {
                samples
                    .iter()
                    .map(|sample| sample.to_bits())
                    .collect::<Vec<_>>()
            };
            assert_eq!(
                bits(&samples),
                bits(&expected),
                "{turn} {rate} {channels} {count} {shift}"
            );
        }
    }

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
    fn aligned_mono_blocks_use_paired_outputs() {
        let data: Vec<_> = (0..1024_i16).flat_map(i16::to_le_bytes).collect();
        for rate in [8000, 24000] {
            let mut mixer = Pcm::new(None);
            let mut scratch = Vec::new();
            for i in 0..3 {
                let block = PcmBlock {
                    data: &data,
                    channels: 1,
                    sample_count: 1024,
                    sample_rate: rate,
                    pts: f64::from(i * 1024) / f64::from(rate),
                };
                super::SINGLE_STEPS.set(0);
                assert!(mixer.mix_slice(block, 0.0, 16000, &mut scratch).is_some());
                assert!(super::SINGLE_STEPS.get() <= 3, "rate {rate}");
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
