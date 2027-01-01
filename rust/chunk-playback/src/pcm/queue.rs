use super::{CAPACITY, FRAME, RATE};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Span {
    pub offset: usize,
    pub first: usize,
    pub count: usize,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Ring {
    pub head: usize,
    pub used: usize,
}

impl Ring {
    fn span(offset: usize, count: usize, capacity: usize) -> Span {
        Span { offset, first: count.min(capacity - offset), count }
    }

    pub fn put(&mut self, count: usize, capacity: usize) -> Span {
        if capacity == 0 {
            return Span::default();
        }
        let count = count.min(capacity - self.used);
        let offset = (self.head + self.used) % capacity;
        self.used += count;
        Self::span(offset, count, capacity)
    }

    pub fn take(&mut self, count: usize, capacity: usize) -> Span {
        let span = Self::span(self.head, count.min(self.used), capacity);
        if span.count != 0 {
            self.head = (self.head + span.count) % capacity;
            self.used -= span.count;
        }
        span
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Clock {
    #[default]
    None,
    Anchor(f64),
    Correct(f64),
    Pause,
    Resume,
    Reset,
    ResetPaused,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Render {
    pub span: Span,
    pub clock: Clock,
    pub hold: Option<f64>,
    pub low: bool,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Queue {
    pub ring: Ring,
    pub end: i64,
    pub overflow_end: i64,
    pub playing: bool,
    pub anchored: bool,
    pub silent: bool,
    pub finished: bool,
    pub notified: bool,
    pub tick: u16,
}

pub fn frames(bytes: usize) -> i64 {
    (bytes / FRAME) as i64
}

impl Queue {
    pub fn start(&self) -> i64 {
        self.end.saturating_sub(frames(self.ring.used))
    }

    pub fn snapshot(&self) -> Span {
        Ring::span(self.ring.head, self.ring.used, CAPACITY)
    }

    pub fn reset(&mut self) {
        *self = Self { playing: self.playing, tick: self.tick, ..Self::default() };
    }

    pub fn clock_after_end(&self, overflow: usize) -> Clock {
        if self.playing && self.finished && self.ring.used == 0 && overflow == 0 { Clock::Resume } else { Clock::None }
    }

    pub fn request(&mut self, overflow: usize, source: bool) -> (Span, usize) {
        if self.ring.used > super::LOW {
            self.notified = false;
            return (Span::default(), 0);
        }
        let room = CAPACITY - self.ring.used;
        if overflow != 0 {
            let start = self.overflow_end.saturating_sub(frames(overflow));
            return (self.append(overflow, room, start), 0);
        }
        if !source {
            self.notified = false;
        }
        (Span::default(), room)
    }

    pub fn append(&mut self, bytes: usize, room: usize, sample: i64) -> Span {
        let span = self.ring.put(room.min(bytes), CAPACITY);
        self.end = sample.saturating_add(frames(span.count));
        if bytes > span.count {
            self.overflow_end = sample.saturating_add(frames(bytes));
        }
        span
    }

    pub fn render(&mut self, requested: usize, writable: usize, time: Option<f64>, low: usize) -> Option<Render> {
        let mut out = Render::default();
        if !self.playing {
            return Some(out);
        }
        if self.silent {
            let keep = i64::from(!self.anchored);
            let elapsed = (time? * RATE - self.start() as f64).round();
            let drop = elapsed.min((frames(self.ring.used) - keep) as f64).max(0.0);
            self.ring.take(drop as usize * FRAME, CAPACITY);
            self.silent = false;
        }
        if self.ring.used != 0 {
            let start = self.start() as f64 / RATE;
            if !self.anchored {
                out.clock = Clock::Anchor(start);
                self.anchored = true;
            } else {
                let next = (self.tick + 1) % 1000;
                if next == 0 && start - time? > 0.01 {
                    out.clock = Clock::Correct(start);
                }
                self.tick = next;
            }
            out.span = self.ring.take(requested.min(writable), CAPACITY);
        } else if self.anchored {
            self.wait(&mut out);
        }
        if out.span.count < requested && self.anchored {
            self.wait(&mut out);
        }
        if !self.notified && self.ring.used <= low {
            self.notified = true;
            out.low = true;
        }
        Some(out)
    }

    fn wait(&mut self, out: &mut Render) {
        self.anchored = false;
        if !self.finished {
            out.hold = Some(self.end as f64 / RATE);
        }
    }
}
