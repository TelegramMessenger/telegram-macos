use super::Track;
use std::ops::Range;

const TICKS: f64 = 705_600_000.0;
const LIMIT: i64 = 100_000_000 * 705_600_000;
const BLOCK: usize = 8192;

pub struct Clip<'a> {
    pub track: &'a Track,
    pub span: Range<i64>,
    pub source: i64,
    pub volume: f32,
}

pub struct MovieBlock {
    pub start: usize,
    pub frames: usize,
    pub rate: u32,
    pub channels: usize,
}

struct Window {
    input: Range<i64>,
    output: Range<usize>,
    offset: f64,
}

impl MovieBlock {
    fn valid(&self) -> bool {
        (1..=BLOCK).contains(&self.frames)
            && (1..=2).contains(&self.channels)
            && (4000..=192000).contains(&self.rate)
            && self.start.checked_add(self.frames).is_some()
    }

    fn window(&self, clip: &Clip<'_>) -> Option<Window> {
        let track = clip.track;
        if track.output != self.rate
            || track.channels != self.channels
            || clip.span.start > clip.span.end
            || [clip.span.start, clip.span.end, clip.source].iter().any(|t| !(-LIMIT..=LIMIT).contains(t))
        {
            return None;
        }
        let position = |tick: i64| ((tick as f64 / TICKS) * f64::from(self.rate) + 0.000_01).round() as i64;
        let origin = position(clip.span.start);
        let start = (origin.max(0) as usize).max(self.start);
        let end = (position(clip.span.end).max(0) as usize).min(self.start + self.frames);
        if clip.volume == 0.0 || start >= end {
            return Some(Window { input: 0..0, output: 0..0, offset: 0.0 });
        }
        let output = (start - self.start) * self.channels..(end - self.start) * self.channels;
        let rate = f64::from(track.input);
        if track.half == 0 {
            let first = ((clip.source as f64 / TICKS) * rate + 0.000_01).floor() as i64 + start as i64 - origin;
            return Some(Window { input: first..first + (end - start) as i64, output, offset: 0.0 });
        }
        let offset = (clip.source - clip.span.start) as f64 / TICKS * rate;
        let center = |i: usize| ((i as f64) * track.step + offset).max(0.0) as i64;
        let half = track.half as i64;
        Some(Window { input: center(start) + 1 - half..center(end - 1) + half + 1, output, offset })
    }

    pub fn input(&self, clip: &Clip<'_>) -> Option<Range<i64>> {
        if !self.valid() {
            return None;
        }
        Some(self.window(clip)?.input)
    }

    pub fn write(&self, clips: &[(Clip<'_>, &[f32])], output: &mut [u8]) -> Option<()> {
        if !self.valid() || output.len() != self.frames * self.channels * 2 {
            return None;
        }
        let mut mixed = vec![0.0; self.frames * self.channels];
        for (clip, samples) in clips {
            let win = self.window(clip)?;
            if win.output.is_empty() {
                continue;
            }
            let track = clip.track;
            let count = (win.input.end - win.input.start) as usize * track.source;
            if samples.len() != count {
                return None;
            }
            let start = self.start + win.output.start / self.channels;
            let first = if track.half == 0 { start as i64 } else { win.input.start };
            if !track.add(samples, first, start, win.offset, clip.volume, &mut mixed[win.output]) {
                return None;
            }
        }
        for (pair, v) in output.as_chunks_mut::<2>().0.iter_mut().zip(mixed) {
            let value = (v * 32768.0).round().min(32767.0) as i16;
            *pair = value.to_le_bytes();
        }
        Some(())
    }
}
