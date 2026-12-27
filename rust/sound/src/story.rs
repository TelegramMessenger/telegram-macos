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
        self.accumulate(bytes.as_chunks::<2>().0, time, |&pair| i16::from_le_bytes(pair).unsigned_abs());
    }

    pub fn add_mixed(&mut self, samples: &[f32], time: f64) {
        self.accumulate(samples, time, |&value| ((value * 32768.0).round().min(32767.0) as i16).unsigned_abs());
    }

    fn accumulate<T>(&mut self, samples: &[T], time: f64, amplitude: impl Fn(&T) -> u16) {
        if !time.is_finite() {
            return;
        }
        let bin = |index: usize| {
            let position = (time + index as f64 / 8000.0) / self.duration;
            ((position.clamp(0.0, 1.0) * BINS as f64) as usize).min(BINS - 1)
        };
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
            self.peaks[bucket] =
                samples[start..end].iter().fold(self.peaks[bucket], |peak, value| peak.max(amplitude(value)));
            start = end;
        }
    }

    pub fn levels(&self) -> [f64; BINS] {
        let peak = self.peaks.iter().copied().fold(1, u16::max);
        self.peaks.map(|value| f64::from(value) / f64::from(peak))
    }
}
