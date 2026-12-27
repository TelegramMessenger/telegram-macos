use std::collections::VecDeque;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Limits {
    max_active_streams: usize,
    max_events_per_minute: usize,
    burst: u32,
    events_per_second: f64,
    coalesce_window: f64,
    max_payload_bytes: usize,
}

impl Limits {
    pub const STANDARD: Limits = Limits {
        max_active_streams: 6,
        max_events_per_minute: 120,
        burst: 8,
        events_per_second: 4.0,
        coalesce_window: 0.25,
        max_payload_bytes: 64 * 1024,
    };

    pub const APP: Limits = Limits {
        max_active_streams: 12,
        max_events_per_minute: 600,
        burst: 24,
        events_per_second: 20.0,
        coalesce_window: 0.1,
        max_payload_bytes: 256 * 1024,
    };

    pub fn new(
        max_active_streams: usize,
        max_events_per_minute: usize,
        burst: u32,
        events_per_second: f64,
        coalesce_window: f64,
        max_payload_bytes: usize,
    ) -> Option<Limits> {
        let usable = max_active_streams > 0
            && max_events_per_minute > 0
            && burst > 0
            && events_per_second.is_finite()
            && events_per_second > 0.0
            && coalesce_window >= 0.0
            && max_payload_bytes > 0;
        usable.then_some(Limits {
            max_active_streams,
            max_events_per_minute,
            burst,
            events_per_second,
            coalesce_window,
            max_payload_bytes,
        })
    }

    pub fn burst(&self) -> u32 {
        self.burst
    }

    pub fn events_per_second(&self) -> f64 {
        self.events_per_second
    }

    pub fn max_events_per_minute(&self) -> usize {
        self.max_events_per_minute
    }

    pub fn max_payload_bytes(&self) -> usize {
        self.max_payload_bytes
    }

    pub fn wait(&self, retry: f64) -> f64 {
        larger(self.coalesce_window, retry)
    }
}

fn larger(left: f64, right: f64) -> f64 {
    if right >= left { right } else { left }
}

pub trait Rate {
    fn new(limits: &Limits, now: f64) -> Self;
    fn delay(&mut self, now: f64) -> Option<f64>;
}

pub enum Decision {
    Allowed,
    MinuteIsFull,
    RetryAfter(f64),
}

pub struct Quota<R> {
    limits: Limits,
    rate: R,
    minute: VecDeque<f64>,
    pub active_streams: usize,
}

impl<R: Rate> Quota<R> {
    pub fn new(limits: Limits, now: f64) -> Quota<R> {
        Quota { rate: R::new(&limits, now), limits, minute: VecDeque::new(), active_streams: 0 }
    }

    pub fn is_full(&self) -> bool {
        self.active_streams >= self.limits.max_active_streams
    }

    pub fn consume(&mut self, now: f64) -> Decision {
        while self.minute.front().is_some_and(|time| now - time >= 60.0) {
            self.minute.pop_front();
        }
        if self.minute.len() >= self.limits.max_events_per_minute {
            return Decision::MinuteIsFull;
        }
        if let Some(delay) = self.rate.delay(now) {
            return Decision::RetryAfter(delay);
        }
        if now.is_nan() || self.minute.back().is_none_or(|&last| last <= now) {
            self.minute.push_back(now);
        } else {
            let at = self.minute.partition_point(|&time| time <= now);
            self.minute.insert(at, now);
        }
        Decision::Allowed
    }
}
