use crate::{Trim, larger, smaller};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Time {
    pub ticks: i64,
    pub timescale: i32,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    pub source: i32,
    pub time: Time,
    pub progress: f32,
}

pub struct FrameSequence {
    start: i32,
    end: i32,
    source_fps: i32,
    output_fps: i32,
    index: i64,
}

impl FrameSequence {
    pub fn new(start: i32, end: i32, fps: i64) -> Option<Self> {
        let source_fps = i32::try_from(fps).ok()?;
        if start < 0 || end <= start || source_fps <= 0 {
            return None;
        }
        Some(Self { start, end, source_fps, output_fps: source_fps.min(30), index: 0 })
    }

    pub fn duration(&self) -> Time {
        Time { ticks: i64::from(self.end - self.start), timescale: self.source_fps }
    }

    pub fn frame(&self, index: i64) -> Option<Frame> {
        let offset = index.checked_mul(i64::from(self.source_fps))? / i64::from(self.output_fps);
        let count = self.duration().ticks;
        if !(0..count).contains(&offset) {
            return None;
        }
        let time = Time { ticks: index, timescale: self.output_fps };
        let shown = (index + 1) as f64 * f64::from(self.source_fps);
        let progress = shown / (f64::from(self.output_fps) * count as f64);
        Some(Frame { source: self.start + offset as i32, time, progress: progress.min(1.0) as f32 })
    }
}

impl Iterator for FrameSequence {
    type Item = Frame;

    fn next(&mut self) -> Option<Frame> {
        let frame = self.frame(self.index)?;
        self.index += 1;
        Some(frame)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct VideoRange {
    pub start_ticks: i64,
    pub end_ticks: i64,
    pub thumbnail_ticks: i64,
    pub key_frame: Option<f64>,
}

impl VideoRange {
    pub const TIMESCALE: i32 = 1000;

    pub fn new(duration: f64, trim: Trim, key_frame: Option<f64>) -> Option<Self> {
        let scale = f64::from(Self::TIMESCALE);
        if !(duration > 0.0
            && duration < i64::MAX as f64 / scale
            && trim.start >= 0.0
            && trim.end <= 1.0
            && trim.start < trim.end)
            || key_frame.is_some_and(|x| !x.is_finite())
        {
            return None;
        }
        let ticks = |fraction: f64| {
            let value = fraction * duration * scale;
            (value < i64::MAX as f64).then_some(value as i64)
        };
        let start_ticks = ticks(trim.start)?;
        let end_ticks = ticks(trim.end)?;
        if end_ticks <= start_ticks {
            return None;
        }
        let cover = smaller(trim.end, larger(trim.start, key_frame.unwrap_or(trim.start)));
        let thumbnail_ticks = ticks(cover)?.clamp(start_ticks, start_ticks.max(end_ticks - 50));
        Some(Self {
            start_ticks,
            end_ticks,
            thumbnail_ticks,
            key_frame: key_frame.map(|_| (thumbnail_ticks - start_ticks) as f64 / scale),
        })
    }

    pub fn start(&self) -> f64 {
        self.start_ticks as f64 / f64::from(Self::TIMESCALE)
    }

    pub fn end(&self) -> f64 {
        self.end_ticks as f64 / f64::from(Self::TIMESCALE)
    }

    pub fn thumbnail_time(&self) -> f64 {
        self.thumbnail_ticks as f64 / f64::from(Self::TIMESCALE)
    }
}
