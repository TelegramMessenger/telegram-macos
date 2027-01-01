const BINS: usize = 80;

pub struct StoryWaveform {
    duration: f64,
    peaks: [u16; BINS],
}

impl StoryWaveform {
    pub fn new(duration: f64) -> Option<Self> {
        (duration.is_finite() && duration > 0.0).then_some(Self { duration, peaks: [0; BINS] })
    }

    pub fn add(&mut self, bytes: &[u8], time: f64) {
        accumulate(&mut self.peaks, bytes.as_chunks::<2>().0, time, self.duration, 8000.0, |&pair| {
            i16::from_le_bytes(pair).unsigned_abs()
        });
    }

    pub fn add_mixed(&mut self, samples: &[f32], time: f64) {
        accumulate(&mut self.peaks, samples, time, self.duration, 8000.0, |&value| {
            ((value * 32768.0).round().min(32767.0) as i16).unsigned_abs()
        });
    }

    pub fn levels(&self) -> [f64; BINS] {
        let peak = self.peaks.iter().copied().fold(1, u16::max);
        self.peaks.map(|value| f64::from(value) / f64::from(peak))
    }
}

fn accumulate<T>(
    peaks: &mut [u16],
    samples: &[T],
    time: f64,
    duration: f64,
    sample_rate: f64,
    amplitude: impl Fn(&T) -> u16,
) {
    if !time.is_finite() || peaks.is_empty() {
        return;
    }
    let count = peaks.len();
    let first = time * sample_rate;
    let total = duration * sample_rate;
    let on_grid = total > 0.0 && total.fract() == 0.0 && first.fract() == 0.0 && sample_rate > 0.0;
    let bin = |index: usize| {
        if on_grid {
            let position = (first + index as f64) * count as f64 / total;
            return (position as usize).min(count - 1);
        }
        let position = (time + index as f64 / sample_rate) / duration;
        ((position.min(1.0).max(0.0) * count as f64) as usize).min(count - 1)
    };
    if !(duration > 0.0 && duration.is_finite() && sample_rate > 0.0 && sample_rate.is_finite()) {
        for (index, sample) in samples.iter().enumerate() {
            let bucket = bin(index);
            peaks[bucket] = peaks[bucket].max(amplitude(sample));
        }
        return;
    }
    let mut start = 0;
    while start < samples.len() {
        let bucket = bin(start);
        let mut end = samples.len();
        if bin(end - 1) != bucket {
            let mut low = start + 1;
            while low < end {
                let middle = low + (end - low) / 2;
                if bin(middle) == bucket {
                    low = middle + 1;
                } else {
                    end = middle;
                }
            }
        }
        peaks[bucket] = samples[start..end].iter().fold(peaks[bucket], |peak, value| peak.max(amplitude(value)));
        start = end;
    }
}

pub fn story_waveform_wire(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if id != 0 {
        return false;
    }
    let Some((header, body)) = input.split_first_chunk::<24>() else {
        return false;
    };
    let (words, []) = header.as_chunks::<8>() else {
        return false;
    };
    let duration = f64::from_le_bytes(words[0]);
    let sample_rate = f64::from_le_bytes(words[1]);
    let time = f64::from_le_bytes(words[2]);
    let (out, []) = output.as_chunks_mut::<2>() else {
        return false;
    };
    if out.is_empty() || body.len() < out.len() * 2 {
        return false;
    }
    let (prior, pcm) = body.split_at(out.len() * 2);
    let mut stack = [0u16; BINS];
    let mut heap = Vec::new();
    let peaks = if out.len() <= BINS {
        &mut stack[..out.len()]
    } else {
        heap.resize(out.len(), 0);
        &mut heap[..]
    };
    for (peak, bytes) in peaks.iter_mut().zip(prior.as_chunks::<2>().0) {
        *peak = u16::from_le_bytes(*bytes);
        if *peak > 32768 {
            return false;
        }
    }
    accumulate(peaks, pcm.as_chunks::<2>().0, time, duration, sample_rate, |&pair| {
        i16::from_le_bytes(pair).unsigned_abs()
    });
    for (value, peak) in out.iter_mut().zip(peaks.iter()) {
        *value = peak.to_le_bytes();
    }
    true
}
