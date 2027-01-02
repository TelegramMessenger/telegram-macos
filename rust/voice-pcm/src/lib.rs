//! The sample arithmetic of voice recording: `packages/MediaRecorder/Sources/VoiceRecording/RecorderPCM.swift`.
//! Bytes are little-endian 16-bit PCM; an odd last byte is left out, as in Swift.

/// 16,000 samples a second, 60 ms, two bytes a sample.
pub const ENCODER_PACKET_BYTES: usize = 16_000 / 1_000 * 60 * 2;

fn samples(bytes: &[u8]) -> impl Iterator<Item = i16> + '_ {
    bytes.as_chunks::<2>().0.iter().map(|&pair| i16::from_le_bytes(pair))
}

pub fn pcm16_samples(bytes: &[u8]) -> Vec<i16> {
    samples(bytes).collect()
}

pub fn pcm16_bytes(values: &[i16]) -> Vec<u8> {
    let mut bytes = vec![0; values.len() * 2];
    for (pair, value) in bytes.as_chunks_mut::<2>().0.iter_mut().zip(values) {
        *pair = value.to_le_bytes();
    }
    bytes
}

/// 16 or 24 kHz to 48 kHz by straight lines between neighbours.
pub struct Upsampler {
    ratio: usize,
    previous: Option<i16>,
}

impl Upsampler {
    /// `None` for any other rate; the caller then takes [`LinearResampler`].
    pub fn new(sample_rate: i32) -> Option<Self> {
        let ratio = match sample_rate {
            16_000 => 3,
            24_000 => 2,
            _ => return None,
        };
        Some(Self { ratio, previous: None })
    }

    fn write_group(ratio: usize, first: i16, second: i16, out: &mut [u8]) {
        let (current, next) = (i32::from(first), i32::from(second));
        let values = if ratio == 3 {
            [current, (2 * current + next) / 3, (current + 2 * next) / 3]
        } else {
            [current, (current + next) / 2, 0]
        };
        for (pair, value) in out.as_chunks_mut::<2>().0.iter_mut().zip(values) {
            *pair = (value as i16).to_le_bytes();
        }
    }

    fn fill<const RATIO: usize>(mut current: i16, input: &[[u8; 2]], output: &mut [u8]) -> i16 {
        let groups = output.as_chunks_mut::<2>().0.as_chunks_mut::<RATIO>().0;
        for (group, &next) in groups.iter_mut().zip(input) {
            let (first, second) = (i32::from(current), i32::from(i16::from_le_bytes(next)));
            let values = if RATIO == 3 {
                [first, (2 * first + second) / 3, (first + 2 * second) / 3]
            } else {
                [first, (first + second) / 2, 0]
            };
            for (pair, value) in group.iter_mut().zip(values) {
                *pair = (value as i16).to_le_bytes();
            }
            current = i16::from_le_bytes(next);
        }
        current
    }

    pub fn resample(&mut self, bytes: &[u8]) -> Vec<u8> {
        let pairs = bytes.as_chunks::<2>().0;
        let count = bytes.len() / 2;
        if count == 0 {
            return Vec::new();
        }
        let (current, input) = match self.previous {
            Some(previous) => (previous, pairs),
            None => (i16::from_le_bytes(pairs[0]), &pairs[1..]),
        };
        let mut output = vec![0; input.len() * self.ratio * 2];
        let current = if self.ratio == 3 {
            Self::fill::<3>(current, input, &mut output)
        } else {
            Self::fill::<2>(current, input, &mut output)
        };
        self.previous = Some(current);
        output
    }

    pub fn finish(&mut self) -> Vec<u8> {
        let Some(previous) = self.previous.take() else { return Vec::new() };
        let mut output = vec![0; self.ratio * 2];
        Self::write_group(self.ratio, previous, previous, &mut output);
        output
    }
}

fn resample_reduced(mut from: i16, rest: &[i16], mut ph: i64, step_in: i64, step_out: i64) -> (Vec<i16>, i64, i16) {
    let divisor = step_out as u32;
    let half = divisor / 2;
    let reciprocal = u64::MAX / u64::from(divisor) + 1;
    let span = rest.len() as u128 * step_out as u128;
    let count = if (ph as u128) < span {
        ((span - 1 - ph as u128) / step_in as u128 + 1) as usize
    } else {
        0
    };
    let mut output = vec![0i16; count];
    let mut out = 0;
    for &to in rest {
        if ph < step_out {
            let base = i64::from(from) * step_out;
            let delta = i64::from(to) - i64::from(from);
            let delta_step = delta * step_in;
            let mut value = base + delta * ph;
            while ph < step_out {
                let magnitude = value.unsigned_abs() as u32 + half;
                let quotient = ((u128::from(magnitude) * u128::from(reciprocal)) >> 64) as i64;
                output[out] = if value < 0 { -quotient } else { quotient } as i16;
                out += 1;
                ph += step_in;
                value += delta_step;
            }
        }
        ph -= step_out;
        from = to;
    }
    (output, ph, from)
}

/// Any rate to any rate by straight lines; the phase is carried between calls.
pub struct LinearResampler {
    input_rate: i64,
    output_rate: i64,
    phase: i64,
    previous: Option<i16>,
}

impl LinearResampler {
    pub fn new(input_rate: i64, output_rate: i64) -> Self {
        Self { input_rate, output_rate, phase: 0, previous: None }
    }

    pub fn resample(&mut self, input: &[i16]) -> Vec<i16> {
        let (input_rate, output_rate) = (self.input_rate, self.output_rate);
        let Some(&first) = input.first() else { return Vec::new() };
        if input_rate <= 0 || output_rate <= 0 || input_rate.max(output_rate) > i64::from(i32::MAX) {
            return Vec::new();
        }
        let mut from = self.previous.unwrap_or(first);
        let mut phase = self.phase;
        let rest = &input[usize::from(self.previous.is_none())..];
        if input_rate % output_rate == 0 {
            let expected = (input.len() as u64).saturating_mul(output_rate as u64) / input_rate as u64;
            let mut output = Vec::with_capacity(expected.min(1 << 24) as usize + 1);
            for &to in rest {
                if phase == 0 {
                    output.push(from);
                    phase = input_rate;
                }
                phase -= output_rate;
                from = to;
            }
            self.phase = phase;
            self.previous = Some(from);
            return output;
        }
        let (mut a, mut b) = (input_rate, output_rate);
        while b != 0 {
            (a, b) = (b, a % b);
        }
        let step_in = input_rate / a;
        let step_out = output_rate / a;
        let ph = phase / a;
        if step_out <= i64::from(u32::MAX / 32_769) {
            let (output, next_phase, last) = resample_reduced(from, rest, ph, step_in, step_out);
            self.phase = next_phase * a;
            self.previous = Some(last);
            return output;
        }
        let expected = (input.len() as u64).saturating_mul(output_rate as u64) / input_rate as u64;
        let mut output = Vec::with_capacity(expected.min(1 << 24) as usize + 1);
        for &to in rest {
            while phase < output_rate {
                let value = i64::from(from) * (output_rate - phase) + i64::from(to) * phase;
                // Rounded half away from zero. Microphone rates keep this in 32 bits, where division is cheaper.
                let magnitude = value.unsigned_abs() + output_rate as u64 / 2;
                let quotient = match u32::try_from(magnitude) {
                    Ok(small) => u64::from(small / output_rate as u32),
                    Err(_) => magnitude / output_rate as u64,
                };
                output.push(if value < 0 { -(quotient as i64) } else { quotient as i64 } as i16);
                phase += input_rate;
            }
            phase -= output_rate;
            from = to;
        }
        self.phase = phase;
        self.previous = Some(from);
        output
    }

    pub fn resample_bytes(&mut self, bytes: &[u8]) -> Vec<u8> {
        if self.input_rate == self.output_rate && (1..=i64::from(i32::MAX)).contains(&self.input_rate) {
            let pairs = bytes.as_chunks::<2>().0;
            let Some((&last, rest)) = pairs.split_last() else { return Vec::new() };
            let mut output = Vec::with_capacity(pairs.len() * 2);
            if let Some(value) = self.previous.replace(i16::from_le_bytes(last)) {
                output.extend_from_slice(&value.to_le_bytes());
            }
            output.extend_from_slice(rest.as_flattened());
            return output;
        }
        pcm16_bytes(&self.resample(&pcm16_samples(bytes)))
    }
}

/// Fills `packet` up to [`ENCODER_PACKET_BYTES`] from `bytes[*offset..]`; true when it is full.
pub fn fill_encoder_packet(packet: &mut Vec<u8>, bytes: &[u8], offset: &mut usize) -> bool {
    let missing = ENCODER_PACKET_BYTES.saturating_sub(packet.len());
    let taken = missing.min(bytes.len().saturating_sub(*offset));
    if taken > 0 {
        packet.extend_from_slice(&bytes[*offset..*offset + taken]);
        *offset += taken;
    }
    packet.len() >= ENCODER_PACKET_BYTES
}

/// The peaks of the recording: one per 100 samples for the waveform, one per 1,200 for the microphone level.
#[derive(Default)]
pub struct WaveformMeter {
    pub samples: Vec<i16>,
    pub peak: i16,
    pub peak_count: usize,
    pub mic_level_peak: i16,
    pub mic_level_peak_count: usize,
}

/// Swift's `min` and `max`, which answer differently from `f64::min` and `f64::max` for NaN.
fn unit(value: f64) -> f64 {
    let low = if value < 1.0 { value } else { 1.0 };
    if low >= 0.0 { low } else { 0.0 }
}

impl WaveformMeter {
    pub fn trim(&mut self, start: f64, end: f64) {
        let count = self.samples.len();
        let lower = count.min((count as f64 * unit(start)) as usize);
        let upper = count.min((count as f64 * unit(end)) as usize);
        if lower != 0 || upper != count {
            self.samples = if lower < upper { self.samples[lower..upper].to_vec() } else { Vec::new() };
        }
        (self.peak, self.peak_count) = (0, 0);
    }

    /// Returns the microphone levels that became due in this packet, in order.
    pub fn consume(&mut self, packet: &[u8]) -> Vec<f32> {
        let mut levels = Vec::new();
        let mut rest = packet.as_chunks::<2>().0;
        while !rest.is_empty() {
            // As many samples as neither counter fills up before the last of them.
            let run = rest.len().min(100usize.saturating_sub(self.peak_count).max(1));
            let run = run.min(1200usize.saturating_sub(self.mic_level_peak_count).max(1));
            let (head, tail) = rest.split_at(run);
            rest = tail;
            let high = head.iter().fold(0, |high, &pair| i16::from_le_bytes(pair).saturating_abs().max(high));
            self.peak = self.peak.max(high);
            self.peak_count += run;
            if self.peak_count >= 100 {
                self.samples.push(self.peak);
                (self.peak, self.peak_count) = (0, 0);
            }
            self.mic_level_peak = self.mic_level_peak.max(high);
            self.mic_level_peak_count += run;
            if self.mic_level_peak_count >= 1200 {
                levels.push(f32::from(self.mic_level_peak) / 4000.0);
                (self.mic_level_peak, self.mic_level_peak_count) = (0, 0);
            }
        }
        levels
    }
}

/// The waveform that is sent with the message: `buckets` peaks (fewer for a short source), cut at a ceiling.
/// `None` for an empty or silent source.
pub fn display_waveform(source: &[i16], buckets: i64) -> Option<(Vec<u8>, i32)> {
    if source.is_empty() || buckets <= 0 {
        return None;
    }
    let total = source.len();
    let count = total.min(usize::try_from(buckets).unwrap_or(usize::MAX));
    let mut peaks = Vec::with_capacity(count);
    let mut sum = 0i64;
    let (width, extra) = (total / count, total % count);
    let mut remainder = 0;
    let mut start = 0;
    for _ in 0..count {
        remainder += extra;
        let mut end = start + width;
        if remainder >= count {
            end += 1;
            remainder -= count;
        }
        let peak = source[start..end].iter().copied().fold(0, i16::max);
        start = end;
        peaks.push(peak);
        sum += i64::from(peak);
    }
    if sum <= 0 {
        return None;
    }
    let calculated = ((sum as f64 * 1.8 / count as f64) as u16).max(2500);
    let ceiling = i16::try_from(calculated).unwrap_or(i16::MAX);
    for peak in &mut peaks {
        *peak = (*peak).min(ceiling);
    }
    Some((pcm16_bytes(&peaks), i32::from(ceiling)))
}
