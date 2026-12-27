use crate::format::TrackFormat;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Sample {
    pub decode_time: i64,
    pub display_delay: i32,
    pub size: i32,
    pub position: i64,
    pub is_keyframe: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Edit {
    pub duration: i64,
    pub media_time: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Chunk {
    pub position: i64,
    pub sample_count: usize,
}

#[derive(Clone, Debug)]
pub struct Track {
    format: TrackFormat,
    sample_count: usize,
    first_decode_time: i64,
    last_decode_time: i64,
    byte_count: i64,
    end_time: i64,
    start_delay: i32,
    last_duration: i64,
    first_size: i32,
    sizes: Vec<i32>,
    stts_runs: Vec<(u32, i64)>,
    ctts_runs: Vec<(u32, i32)>,
    has_nonzero_delay: bool,
    keyframes: Vec<u32>,
    leading_keyframes: usize,
    has_non_keyframe: bool,
    chunks: Vec<Chunk>,
    chunk_size: i64,
    chunk_end: Option<i64>,
}

impl Track {
    pub fn new(format: TrackFormat) -> Self {
        Self {
            format,
            sample_count: 0,
            first_decode_time: 0,
            last_decode_time: 0,
            byte_count: 0,
            end_time: 0,
            start_delay: 0,
            last_duration: 0,
            first_size: 0,
            sizes: Vec::new(),
            stts_runs: Vec::new(),
            ctts_runs: Vec::new(),
            has_nonzero_delay: false,
            keyframes: Vec::new(),
            leading_keyframes: 0,
            has_non_keyframe: false,
            chunks: Vec::new(),
            chunk_size: 0,
            chunk_end: None,
        }
    }

    pub fn format(&self) -> &TrackFormat {
        &self.format
    }

    pub fn sample_count(&self) -> usize {
        self.sample_count
    }

    pub fn is_empty(&self) -> bool {
        self.sample_count == 0
    }

    pub fn byte_count(&self) -> i64 {
        self.byte_count
    }

    pub fn end_time(&self) -> i64 {
        self.end_time
    }

    pub fn reserve(&mut self, _additional: usize) {}

    pub fn add(&mut self, sample: Sample, duration: i64) {
        let end = clamp_i64(i128::from(sample.decode_time) + i128::from(sample.display_delay) + i128::from(duration));
        if self.sample_count == 0 {
            self.first_decode_time = sample.decode_time;
            self.start_delay = sample.display_delay;
            self.end_time = end;
            self.first_size = sample.size;
        } else {
            let delta = clamp_i64(i128::from(sample.decode_time) - i128::from(self.last_decode_time));
            if let Some(last) = self.stts_runs.last_mut()
                && last.1 == delta
                && last.0 != u32::MAX
            {
                last.0 += 1;
            } else {
                self.stts_runs.push((1, delta));
            }
            if sample.decode_time <= 0 && sample.display_delay < self.start_delay {
                self.start_delay = sample.display_delay;
            }
            self.end_time = self.end_time.max(end);
            if !self.sizes.is_empty() {
                self.sizes.push(sample.size);
            } else if sample.size != self.first_size {
                self.sizes.reserve(self.sample_count + 1);
                self.sizes.resize(self.sample_count, self.first_size);
                self.sizes.push(sample.size);
            }
        }
        self.last_decode_time = sample.decode_time;
        self.last_duration = duration;
        self.byte_count = self.byte_count.saturating_add(i64::from(sample.size));
        if sample.display_delay != 0 {
            self.has_nonzero_delay = true;
        }
        if let Some(last) = self.ctts_runs.last_mut()
            && last.1 == sample.display_delay
            && last.0 != u32::MAX
        {
            last.0 += 1;
        } else {
            self.ctts_runs.push((1, sample.display_delay));
        }
        if self.format.is_video() {
            if sample.is_keyframe {
                if self.has_non_keyframe {
                    self.keyframes.push((self.sample_count + 1) as u32);
                } else {
                    self.leading_keyframes += 1;
                }
            } else if !self.has_non_keyframe {
                self.has_non_keyframe = true;
                if self.leading_keyframes > 0 {
                    self.keyframes.reserve(self.leading_keyframes);
                    for index in 1..=self.leading_keyframes {
                        self.keyframes.push(index as u32);
                    }
                    self.leading_keyframes = 0;
                }
            }
        }
        if Some(sample.position) == self.chunk_end && self.chunk_size.saturating_add(i64::from(sample.size)) < (1 << 20)
        {
            if let Some(last) = self.chunks.last_mut() {
                last.sample_count += 1;
            }
            self.chunk_size = self.chunk_size.saturating_add(i64::from(sample.size));
        } else {
            self.chunks.push(Chunk { position: sample.position, sample_count: 1 });
            self.chunk_size = i64::from(sample.size);
        }
        self.chunk_end = sample.position.checked_add(i64::from(sample.size));
        self.sample_count += 1;
    }

    fn start_time(&self) -> i128 {
        i128::from(if self.sample_count == 0 { 0 } else { self.first_decode_time }) + i128::from(self.start_delay)
    }

    pub fn duration(&self) -> i64 {
        clamp_i64(i128::from(self.end_time) - self.start_time())
    }

    pub(crate) fn last_sample_duration(&self) -> i64 {
        let span = i128::from(self.end_time) - self.start_time().max(0) - i128::from(self.last_decode_time)
            + i128::from(self.first_decode_time);
        clamp_i64(i128::from(self.last_duration).max(span))
    }

    pub fn duration_at(&self, index: usize) -> i64 {
        if index >= self.sample_count {
            return 0;
        }
        if index + 1 == self.sample_count {
            return self.last_sample_duration();
        }
        let mut remaining = index;
        for &(count, delta) in &self.stts_runs {
            let count = count as usize;
            if remaining < count {
                return delta;
            }
            remaining -= count;
        }
        0
    }

    pub fn bit_rate(&self) -> i64 {
        if self.sample_count == 0 {
            return 0;
        }
        let decode_duration =
            i128::from(self.last_decode_time) - i128::from(self.first_decode_time) + i128::from(self.last_duration);
        if decode_duration <= 0 || self.byte_count < 0 {
            return 0;
        }
        let bits = u128::from(self.byte_count as u64) * 8 * u128::from(self.format.timescale());
        i64::from((bits / (decode_duration as u128)) as u32)
    }

    pub fn edits(&self) -> Vec<Edit> {
        if self.sample_count == 0 {
            return Vec::new();
        }
        let start_ms = self.milliseconds(self.start_time(), false);
        let length = self.milliseconds(i128::from(self.end_time) - self.start_time(), true);
        if start_ms <= 0 {
            vec![Edit {
                duration: clamp_i64(length + start_ms),
                media_time: clamp_i64((-i128::from(self.first_decode_time)).max(0)),
            }]
        } else {
            vec![
                Edit { duration: clamp_i64(start_ms), media_time: -1 },
                Edit { duration: clamp_i64(length), media_time: i64::from(self.start_delay) },
            ]
        }
    }

    pub fn end_milliseconds(&self) -> i64 {
        clamp_i64(self.milliseconds(i128::from(self.end_time), true))
    }

    pub fn chunks(&self) -> &[Chunk] {
        &self.chunks
    }

    pub(crate) fn stts_runs(&self) -> &[(u32, i64)] {
        &self.stts_runs
    }

    pub(crate) fn ctts_runs(&self) -> Option<&[(u32, i32)]> {
        self.has_nonzero_delay.then_some(&self.ctts_runs)
    }

    pub(crate) fn sync_samples(&self) -> Option<&[u32]> {
        (self.format.is_video() && self.has_non_keyframe && !self.keyframes.is_empty()).then_some(&self.keyframes)
    }

    pub(crate) fn uniform_size(&self) -> Option<i32> {
        self.sizes.is_empty().then_some(self.first_size)
    }

    pub(crate) fn sample_sizes(&self) -> &[i32] {
        &self.sizes
    }

    fn milliseconds(&self, time: i128, rounded_up: bool) -> i128 {
        let scale = i128::from(self.format.timescale());
        let scaled = time * 1000;
        let whole = scaled / scale;
        let rest = scaled % scale;
        if rounded_up {
            if rest > 0 { whole + 1 } else { whole }
        } else if rest < 0 {
            whole - 1
        } else {
            whole
        }
    }
}

fn clamp_i64(value: i128) -> i64 {
    value.clamp(i128::from(i64::MIN), i128::from(i64::MAX)) as i64
}
