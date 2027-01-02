use crate::{Gather, Levels, RATE, Rate, Waveform, waveform};

pub const PACKET_BYTES: usize = 16_000 / 1_000 * 60 * 2;

#[derive(Clone, Debug, Default)]
enum Source {
    #[default]
    Direct,
    Resample(Rate),
    Invalid,
}

#[derive(Clone, Debug, Default)]
pub struct Capture {
    source: Source,
    pending: Gather<u8, PACKET_BYTES>,
    levels: Levels,
    scratch: Vec<i16>,
    converted: Vec<u8>,
    state_timestamp: Option<f64>,
    kept_duration: Option<f64>,
}

impl Capture {
    pub fn set_rate(&mut self, sample_rate: i64) {
        self.source = if sample_rate == RATE as i64 {
            Source::Direct
        } else if let Some(rate) = Rate::new(sample_rate) {
            Source::Resample(rate)
        } else {
            Source::Invalid
        };
    }

    pub fn clear_rate(&mut self) {
        self.source = Source::Direct;
    }

    pub fn receive(&mut self, input: &[u8], output: &mut Vec<u8>) {
        match &mut self.source {
            Source::Direct => self.consume(input, output),
            Source::Resample(rate) => {
                if input.len() < 2 {
                    return;
                }
                let needed = rate.room(input);
                if self.scratch.len() < needed {
                    self.scratch.resize(needed, 0);
                }
                let Some(written) = rate.convert(input, &mut self.scratch[..needed]) else {
                    return;
                };
                self.converted.clear();
                self.converted.reserve(written * 2);
                for &sample in &self.scratch[..written] {
                    self.converted.extend_from_slice(&sample.to_le_bytes());
                }
                let mut rest = self.converted.as_slice();
                while !rest.is_empty() {
                    let (taken, packet) = self.pending.next(rest);
                    if let Some(packet) = packet {
                        output.extend_from_slice(packet);
                    }
                    rest = &rest[taken..];
                }
            }
            Source::Invalid => {}
        }
    }

    pub fn consume(&mut self, mut pcm: &[u8], output: &mut Vec<u8>) {
        while !pcm.is_empty() {
            let (taken, packet) = self.pending.next(pcm);
            if let Some(packet) = packet {
                output.extend_from_slice(packet);
            }
            pcm = &pcm[taken..];
        }
    }

    pub fn finish_rate(&mut self, output: &mut Vec<u8>) {
        let Source::Resample(rate) = &mut self.source else {
            return;
        };
        let (samples, count) = rate.finish();
        if count == 0 {
            return;
        }
        let mut tail = [0u8; 6];
        for (dst, &sample) in tail.as_chunks_mut::<2>().0.iter_mut().zip(&samples[..count]) {
            *dst = sample.to_le_bytes();
        }
        self.consume(&tail[..count * 2], output);
    }

    pub fn tap_tail(&self) -> Vec<u8> {
        let mut out = self.pending.held().to_vec();
        if let Source::Resample(rate) = &self.source {
            let mut cloned = rate.clone();
            let (samples, count) = cloned.finish();
            for &sample in &samples[..count] {
                out.extend_from_slice(&sample.to_le_bytes());
            }
        }
        out
    }

    pub fn held(&self) -> &[u8] {
        self.pending.held()
    }

    pub fn clear_pending(&mut self) {
        self.pending.clear();
    }

    pub fn meter(&mut self, packet: &[u8], report: impl FnMut(f32)) {
        let pairs = packet.as_chunks::<2>().0;
        self.scratch.clear();
        self.scratch.extend(pairs.iter().map(|&bytes| i16::from_le_bytes(bytes)));
        self.levels.add(&self.scratch, report);
    }

    pub fn meter_and_throttle(&mut self, packet: &[u8], timestamp: f64, paused: bool) -> (Vec<f32>, bool) {
        let mut reported = Vec::new();
        self.meter(packet, |level| reported.push(level));
        let should_report = if !paused && self.state_timestamp.is_none_or(|prev| prev + 0.1 < timestamp) {
            self.state_timestamp = Some(timestamp);
            true
        } else {
            false
        };
        (reported, should_report)
    }

    pub fn reset_timestamp(&mut self) {
        self.state_timestamp = None;
    }

    pub fn plan_trim(paused: bool, lower: f64, upper: f64, duration: f64) -> u8 {
        if !paused
            || !duration.is_finite()
            || duration <= 0.0
            || !lower.is_finite()
            || !upper.is_finite()
            || lower < 0.0
            || lower >= upper
            || upper > duration
        {
            return 0;
        }
        if lower > 0.0 || upper < duration { 2 } else { 1 }
    }

    pub fn trim_range(&mut self, lower: f64, upper: f64, duration: f64) {
        self.levels.trim(lower / duration, upper / duration);
        self.state_timestamp = None;
    }

    pub fn keep_stored(&mut self, stored: f64, whole: f64) -> bool {
        if !(stored > 0.0 && stored <= whole) {
            return false;
        }
        self.levels.trim(0.0, stored / whole);
        self.kept_duration = Some(stored);
        true
    }

    pub fn effective_duration(&self, encoded: f64) -> f64 {
        self.kept_duration.unwrap_or(encoded)
    }

    pub fn reset_levels(&mut self) {
        self.levels = Levels::default();
    }

    pub fn trim(&mut self, start: f64, end: f64) {
        self.levels.trim(start, end);
    }

    pub fn peaks(&self) -> &[i16] {
        self.levels.peaks()
    }

    pub fn peak_count(&self) -> usize {
        self.levels.peak_count()
    }

    pub fn waveform(&self, buckets: usize) -> Option<Waveform> {
        waveform(self.levels.peaks(), buckets)
    }
}
