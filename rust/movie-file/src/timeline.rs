use std::cmp::Reverse;
use std::collections::BinaryHeap;

pub const REORDER_PROBE_COUNT: usize = 16;

const AAC_SAMPLE_RATES: [i64; 13] =
    [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350];

#[derive(Clone, Debug)]
pub struct Timeline {
    frame_ticks: i64,
    reorder_depth: Option<i64>,
    first_time: i64,
    packet_index: i64,
    pending_times: BinaryHeap<Reverse<i64>>,
    last_decode_time: Option<i64>,
}

impl Timeline {
    pub fn new(timescale: i32, frame_rate: f64) -> Self {
        let rate = if frame_rate.is_finite() && frame_rate > 0.0 { frame_rate } else { 30.0 };
        let rounded = (f64::from(timescale) / rate).round();
        let clamped = fmin(fmax(rounded, 1.0), f64::from(i32::MAX));
        Self {
            frame_ticks: clamped as i64,
            reorder_depth: None,
            first_time: 0,
            packet_index: 0,
            pending_times: BinaryHeap::new(),
            last_decode_time: None,
        }
    }

    pub fn frame_ticks(&self) -> i64 {
        self.frame_ticks
    }

    pub fn is_resolved(&self) -> bool {
        self.reorder_depth.is_some()
    }

    pub fn resolve(&mut self, presentation_times: &[i64], minimum_depth: i64) {
        if self.reorder_depth.is_some() {
            return;
        }
        let mut sorted = presentation_times.to_vec();
        sorted.sort_unstable();
        let mut depth = minimum_depth;
        for (offset, &pts) in presentation_times.iter().enumerate() {
            let first = sorted.partition_point(|&value| value < pts);
            let lag = (offset as i64).saturating_sub(first as i64);
            if lag > depth {
                depth = lag;
            }
        }
        self.reorder_depth = Some(depth);
        self.first_time = sorted.first().copied().unwrap_or(0);
    }

    pub fn decode_time(&mut self, presentation_time: i64) -> i64 {
        let depth = self.reorder_depth.unwrap_or(0);
        self.pending_times.push(Reverse(presentation_time));
        let scheduled = if self.packet_index < depth {
            let gap = depth.saturating_sub(self.packet_index);
            self.first_time.saturating_sub(gap.saturating_mul(self.frame_ticks))
        } else {
            self.pending_times.pop().map_or(presentation_time, |Reverse(t)| t)
        };
        self.packet_index = self.packet_index.saturating_add(1);
        let mut result = scheduled.min(presentation_time);
        if let Some(last) = self.last_decode_time
            && result <= last
        {
            result = last.saturating_add(1);
        }
        self.last_decode_time = Some(result);
        result
    }

    pub fn reserved_header_size(duration: f64, frame_rate: f64, audio_sample_rate: i64) -> i64 {
        let video_samples = (duration * frame_rate * 1.02).ceil() + 2.0;
        let audio_samples = (duration * (audio_sample_rate as f64) / 1024.0 * 1.02).ceil() + 2.0;
        let chunks = (duration / 0.5).ceil() + 4.0;
        let video_bytes = video_samples * (5.0 + 8.0 + 8.0 + 0.5) + chunks * 2.0 * 20.0;
        let audio_bytes = audio_samples * 5.0 + chunks * 20.0;
        let total = (video_bytes + audio_bytes) as i64;
        (64 * 1024_i64).max(total.saturating_add(64 * 1024))
    }

    pub fn aac_decoder_configuration(sample_rate: i64, channels: i64) -> [u8; 2] {
        let frequency_index = AAC_SAMPLE_RATES.iter().position(|&rate| rate == sample_rate).unwrap_or(4) as i64;
        let value = (2_i64 << 11) | (frequency_index << 7) | channels.wrapping_shl(3);
        [((value >> 8) & 0xff) as u8, (value & 0xff) as u8]
    }
}

#[derive(Clone, Debug)]
pub struct Interleaving {
    pub has_audio: bool,
    pub last_video_time: f64,
    pub last_audio_time: f64,
    pub video_finished: bool,
    pub audio_finished: bool,
    encoded_frames: i64,
    pending_frames: i64,
    pending_frame_limit: i64,
}

impl Default for Interleaving {
    fn default() -> Self {
        Self::new()
    }
}

impl Interleaving {
    const WINDOW: f64 = 1.0;

    pub fn new() -> Self {
        Self {
            has_audio: false,
            last_video_time: 0.0,
            last_audio_time: 0.0,
            video_finished: false,
            audio_finished: false,
            encoded_frames: 0,
            pending_frames: 0,
            pending_frame_limit: 8,
        }
    }

    pub fn encoded_frames(&self) -> i64 {
        self.encoded_frames
    }

    pub fn is_encoder_full(&self) -> bool {
        self.pending_frames >= self.pending_frame_limit
    }

    pub fn accepts_video(&self) -> bool {
        !self.is_encoder_full()
            && (!self.has_audio || self.audio_finished || self.last_video_time <= self.last_audio_time + Self::WINDOW)
    }

    pub fn accepts_audio(&self) -> bool {
        self.video_finished || self.last_audio_time <= self.last_video_time + Self::WINDOW
    }

    pub fn submit_frame(&mut self, time: f64) {
        self.last_video_time = time;
        self.pending_frames = self.pending_frames.saturating_add(1);
    }

    pub fn withdraw_frame(&mut self) {
        self.pending_frames = self.pending_frames.saturating_sub(1);
    }

    pub fn finish_frame(&mut self) {
        self.pending_frames = self.pending_frames.saturating_sub(1);
        self.encoded_frames = self.encoded_frames.saturating_add(1);
    }

    pub fn raise_limit(&mut self, if_stalled_since: i64) {
        if self.encoded_frames == if_stalled_since && self.is_encoder_full() {
            self.pending_frame_limit = self.pending_frame_limit.saturating_add(1);
        }
    }
}

fn fmin(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn fmax(a: f64, b: f64) -> f64 {
    if b > a { b } else { a }
}
