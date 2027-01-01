#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Track {
    Audio,
    Video,
}

impl Track {
    pub fn capacity(self) -> usize {
        match self {
            Self::Audio => 256,
            Self::Video => 4,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Frame {
    pub start: f64,
    pub end: f64,
    pub duration: f64,
}

impl Frame {
    pub(super) fn seek_time(self, track: Track, target: f64) -> Option<f64> {
        if target > 0.0 {
            match track {
                Track::Video if self.start < target => {
                    return (self.end.is_finite() && self.end > target).then_some(target);
                }
                Track::Audio if self.end <= target => return None,
                _ => {}
            }
        }
        Some(self.start)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) enum Status {
    Waiting(f64),
    Full(f64),
    Finished(f64),
}

pub(super) fn limiting(video: Option<Status>, audio: Option<Status>) -> Option<Status> {
    use Status::*;
    match (video, audio) {
        (None, _) | (_, Some(Waiting(_))) => audio,
        (_, None) | (Some(Waiting(_)), _) => video,
        (Some(Full(v)), Some(Full(a))) => {
            if a < v {
                audio
            } else {
                video
            }
        }
        (Some(Finished(v)), Some(Finished(a))) => {
            if a < v {
                video
            } else {
                audio
            }
        }
        (Some(Full(_)), Some(Finished(_))) => video,
        (Some(Finished(_)), Some(Full(_))) => audio,
    }
}

pub(super) struct Queue {
    pub(super) track: Track,
    pub(super) duration: f64,
    durations: Box<[f64]>,
    head: usize,
    count: usize,
    end: Option<f64>,
    waiting: bool,
    ended: bool,
}

impl Queue {
    pub fn new(track: Track, duration: f64) -> Self {
        Self {
            track,
            duration,
            durations: vec![0.0; track.capacity()].into_boxed_slice(),
            head: 0,
            count: 0,
            end: None,
            waiting: false,
            ended: false,
        }
    }

    pub fn has_frames(&self) -> bool {
        self.count != 0
    }

    pub fn ended(&self) -> bool {
        self.ended
    }

    pub fn finish(&mut self) {
        self.ended = true;
    }

    pub fn can_read(&self, until: f64) -> bool {
        !self.ended && self.count < self.durations.len() && self.end.is_none_or(|end| end < until)
    }

    pub fn push(&mut self, frame: Frame) -> Option<usize> {
        if self.ended || self.count == self.durations.len() {
            return None;
        }
        let slot = (self.head + self.count) % self.durations.len();
        self.durations[slot] = frame.duration;
        self.count += 1;
        self.end = Some(self.end.unwrap_or(0.0).max(frame.end));
        Some(slot)
    }

    pub fn take(&mut self) -> Option<usize> {
        if self.count == 0 {
            return None;
        }
        let slot = self.head;
        self.head = (slot + 1) % self.durations.len();
        self.count -= 1;
        Some(slot)
    }

    pub fn poll(&mut self, now: f64, first: bool) -> (Status, Option<f64>) {
        if self.ended {
            return (Status::Finished(self.end.unwrap_or(self.duration)), None);
        }
        let (high, low, stall): (f64, f64, f64) = match self.track {
            Track::Audio => (3.0, 2.0, 1.0),
            Track::Video => (0.15, 0.03, 0.01),
        };
        let duration = self.durations[self.head];
        let low = if self.has_frames() && duration.is_finite() && duration > 0.0 {
            low.min(duration * (self.durations.len() / 2).max(1) as f64)
        } else {
            low
        };
        let end = self.end.unwrap_or(now);
        let buffered = end - now;
        let refill = now + (buffered - low).max(0.0);
        let request = (first || refill <= now).then_some(now + high);
        let status = if buffered >= low {
            self.waiting = false;
            Status::Full(if refill > now { refill } else { end })
        } else if !self.waiting && buffered > stall.min(low / 2.0) {
            Status::Full(end)
        } else {
            self.waiting = true;
            Status::Waiting((buffered / low).max(0.0))
        };
        (status, request)
    }
}

#[cfg(test)]
mod tests;
