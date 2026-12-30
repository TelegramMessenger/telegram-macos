use crate::PART_DURATION_MS;
use std::collections::VecDeque;

/// A segment that became ready.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Entry {
    pub timestamp_ms: i64,
    pub audio_duration_ms: Option<i64>,
    pub has_video: bool,
    pub ready_time: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Event {
    /// The playhead enters the segment; `announced` when its play already went out.
    Play {
        timestamp_ms: i64,
        host_time: f64,
        offset_ms: i64,
        announced: bool,
    },
    /// The next segment will start at `host_time`, unless the timeline is cleared first.
    Announce {
        timestamp_ms: i64,
        host_time: f64,
    },
    Stall {
        host_time: f64,
    },
}

#[derive(Clone, Copy, Debug)]
struct Current {
    entry: Entry,
    start_time: f64,
    offset_ms: i64,
}

/// What is heard now. Until the next event only the caller's clock moves it.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Playhead {
    pub start_time: f64,
    /// Media time at `start_time`; during a stall, where the last segment ended.
    pub position_ms: Option<i64>,
    /// What the segment had left at `start_time`.
    pub left_ms: i64,
    /// What is ready behind the segment.
    pub waiting_ms: i64,
}

/// The playback clock of a listener's stream. Times are seconds of the caller's monotonic clock.
#[derive(Clone, Debug)]
pub struct Listener {
    start_buffer_ms: i64,
    resume_buffer_ms: i64,
    /// Where in the first segment playback starts.
    pub first_offset_ms: i64,
    queue: VecDeque<Entry>,
    current: Option<Current>,
    has_started: bool,
    last_position_ms: Option<i64>,
    announced_timestamp_ms: Option<i64>,
}

impl Listener {
    pub fn new(start_buffer_ms: i64, resume_buffer_ms: i64) -> Self {
        Self {
            start_buffer_ms,
            resume_buffer_ms,
            first_offset_ms: 0,
            queue: VecDeque::new(),
            current: None,
            has_started: false,
            last_position_ms: None,
            announced_timestamp_ms: None,
        }
    }

    pub fn append(&mut self, entry: Entry) {
        self.queue.push_back(entry);
    }

    pub fn playing(&self) -> Option<i64> {
        self.current.map(|current| current.entry.timestamp_ms)
    }

    pub fn playhead(&self) -> Playhead {
        let waiting_ms = self.waiting_ms();
        let Some(Current { entry, start_time, offset_ms }) = self.current else {
            return Playhead { position_ms: self.last_position_ms, waiting_ms, ..Playhead::default() };
        };
        Playhead {
            start_time,
            position_ms: Some(entry.timestamp_ms.saturating_add(offset_ms)),
            left_ms: PART_DURATION_MS.saturating_sub(offset_ms),
            waiting_ms,
        }
    }

    fn waiting_ms(&self) -> i64 {
        let ready = (self.queue.len() as i64).saturating_mul(PART_DURATION_MS);
        if self.has_started { ready } else { ready.saturating_sub(self.first_offset_ms).max(0) }
    }

    fn end_time(&self, current: &Current) -> f64 {
        let full_end = current.start_time + PART_DURATION_MS.saturating_sub(current.offset_ms) as f64 / 1000.0;
        if !current.entry.has_video
            && let Some(audio) = current.entry.audio_duration_ms
            && audio < PART_DURATION_MS
            && let Some(next) = self.queue.front()
        {
            let audio_end = current.start_time + audio.saturating_sub(current.offset_ms).max(0) as f64 / 1000.0;
            // Swift's `min(fullEnd, max(audioEnd, next.readyTime))`.
            let ready = if next.ready_time >= audio_end { next.ready_time } else { audio_end };
            return if ready < full_end { ready } else { full_end };
        }
        full_end
    }

    /// When `next_event` has to run next; nothing while nothing plays.
    pub fn next_wake_time(&self) -> Option<f64> {
        self.current.map(|current| self.end_time(&current))
    }

    pub fn next_event(&mut self, now: f64) -> Option<Event> {
        let Some(current) = self.current else { return self.start(now) };
        let host_time = self.end_time(&current);
        if let Some(&Entry { timestamp_ms, .. }) = self.queue.front()
            && self.announced_timestamp_ms != Some(timestamp_ms)
        {
            self.announced_timestamp_ms = Some(timestamp_ms);
            return Some(Event::Announce { timestamp_ms, host_time });
        }
        if now + 1e-9 < host_time {
            return None;
        }
        let played = ((host_time - current.start_time) * 1000.0).round() as i64;
        let position = current.entry.timestamp_ms.saturating_add(current.offset_ms);
        self.last_position_ms = Some(position.saturating_add(played));
        self.current = self.queue.pop_front().map(|entry| Current { entry, start_time: host_time, offset_ms: 0 });
        Some(match self.playing() {
            Some(timestamp_ms) => Event::Play { timestamp_ms, host_time, offset_ms: 0, announced: true },
            None => Event::Stall { host_time },
        })
    }

    fn start(&mut self, host_time: f64) -> Option<Event> {
        let threshold = if self.has_started { self.resume_buffer_ms } else { self.start_buffer_ms };
        if self.waiting_ms() < threshold {
            return None;
        }
        let entry = self.queue.pop_front()?;
        let offset_ms = if self.has_started { 0 } else { self.first_offset_ms };
        self.has_started = true;
        self.current = Some(Current { entry, start_time: host_time, offset_ms });
        Some(Event::Play { timestamp_ms: entry.timestamp_ms, host_time, offset_ms, announced: false })
    }

    pub fn clear(&mut self) {
        self.queue.clear();
        self.current = None;
        self.announced_timestamp_ms = None;
    }
}
