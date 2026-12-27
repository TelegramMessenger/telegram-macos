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

// Whole milliseconds since `start`, rounded down.
fn elapsed_ms(now: f64, start: f64) -> i64 {
    ((now - start) * 1000.0).floor() as i64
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

    pub fn queued(&self) -> impl Iterator<Item = &Entry> {
        self.queue.iter()
    }

    /// The playing segment, when it started and where in it.
    pub fn current(&self) -> Option<(Entry, f64, i64)> {
        self.current.map(|current| (current.entry, current.start_time, current.offset_ms))
    }

    /// What is ready ahead of the playhead.
    pub fn buffered_ahead_ms(&self, now: f64) -> i64 {
        let mut result = (self.queue.len() as i64).saturating_mul(PART_DURATION_MS);
        if let Some(current) = self.current {
            let left = (PART_DURATION_MS.saturating_sub(current.offset_ms))
                .saturating_sub(elapsed_ms(now, current.start_time));
            result = result.saturating_add(left.max(0));
        } else if !self.has_started {
            result = result.saturating_sub(self.first_offset_ms);
        }
        result.max(0)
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

    /// When `advance` has to run next; nothing while nothing plays.
    pub fn next_wake_time(&self) -> Option<f64> {
        self.current.map(|current| self.end_time(&current))
    }

    pub fn advance(&mut self, now: f64) -> Vec<Event> {
        let mut events = Vec::new();
        loop {
            if let Some(current) = self.current {
                let end = self.end_time(&current);
                if let Some(next) = self.queue.front()
                    && self.announced_timestamp_ms != Some(next.timestamp_ms)
                {
                    self.announced_timestamp_ms = Some(next.timestamp_ms);
                    events.push(Event::Announce { timestamp_ms: next.timestamp_ms, host_time: end });
                }
                if now + 1e-9 < end {
                    break;
                }
                let played = ((end - current.start_time) * 1000.0).round() as i64;
                let position = current.entry.timestamp_ms.saturating_add(current.offset_ms);
                self.last_position_ms = Some(position.saturating_add(played));
                let Some(next) = self.queue.pop_front() else {
                    self.current = None;
                    events.push(Event::Stall { host_time: end });
                    break;
                };
                self.current = Some(Current { entry: next, start_time: end, offset_ms: 0 });
                let timestamp_ms = next.timestamp_ms;
                events.push(Event::Play { timestamp_ms, host_time: end, offset_ms: 0, announced: true });
            } else {
                let threshold = if self.has_started { self.resume_buffer_ms } else { self.start_buffer_ms };
                if self.queue.is_empty() || self.buffered_ahead_ms(now) < threshold {
                    break;
                }
                let Some(next) = self.queue.pop_front() else { break };
                let offset_ms = if self.has_started { 0 } else { self.first_offset_ms };
                self.has_started = true;
                self.current = Some(Current { entry: next, start_time: now, offset_ms });
                let timestamp_ms = next.timestamp_ms;
                events.push(Event::Play { timestamp_ms, host_time: now, offset_ms, announced: false });
            }
        }
        events
    }

    /// Media time at the playhead; during a stall, where the last segment ended.
    pub fn position_ms(&self, now: f64) -> Option<i64> {
        let Some(current) = self.current else { return self.last_position_ms };
        let available = PART_DURATION_MS.saturating_sub(current.offset_ms);
        let elapsed = elapsed_ms(now, current.start_time).max(0).min(available);
        Some(current.entry.timestamp_ms.saturating_add(current.offset_ms).saturating_add(elapsed))
    }

    /// The timestamps of the segments still held, playing one first; they are dropped.
    pub fn remove_all(&mut self) -> Vec<i64> {
        let playing = self.current.take().map(|current| current.entry.timestamp_ms);
        let result = playing.into_iter().chain(self.queue.drain(..).map(|entry| entry.timestamp_ms)).collect();
        self.announced_timestamp_ms = None;
        result
    }
}
