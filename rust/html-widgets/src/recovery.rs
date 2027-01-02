use crate::{
    policy::{BACKOFF_LIMIT, BACKOFF_START, backoff},
    stops,
};

#[derive(Debug, PartialEq, Eq)]
pub enum Step {
    Wait,
    Restart,
    Suspend,
    Crash,
}

#[derive(Default)]
pub struct Recovery {
    suspended: bool,
    backoff: f64,
    restarts: Vec<f64>,
}

impl Recovery {
    pub fn count(&self) -> usize {
        self.restarts.len()
    }

    pub fn suspended(&self) -> bool {
        self.suspended
    }

    pub fn step(&mut self, reason: Option<&str>, host_stop: bool, restarting: bool, now: f64) -> Step {
        if reason == Some(stops::ENDED) || (reason.is_some() && host_stop) {
            if restarting {
                return Step::Wait;
            }
            if self.restart(now) {
                return Step::Restart;
            }
        }
        if stops::service(reason) { Step::Suspend } else { Step::Crash }
    }

    pub fn restart(&mut self, now: f64) -> bool {
        self.restarts.retain(|&t| now - t < 60.);
        let allowed = self.restarts.len() < 3;
        if allowed {
            self.restarts.push(now)
        }
        allowed
    }

    pub fn suspend(&mut self, start: f64) -> f64 {
        self.suspended = true;
        self.backoff = backoff(self.backoff, start, BACKOFF_LIMIT);
        self.backoff
    }

    pub fn resume(&mut self) {
        self.suspended = false;
        self.restarts.clear()
    }
}

pub struct Pause {
    pub length: f64,
    end: f64,
    last: f64,
}

impl Default for Pause {
    fn default() -> Self {
        Self { length: 0., end: 0., last: f64::NEG_INFINITY }
    }
}

impl Pause {
    pub fn trip(&mut self, now: f64) {
        if now - self.last > 600. {
            self.length = 0.
        }
        self.length = backoff(self.length, BACKOFF_START, BACKOFF_LIMIT);
        self.last = now;
        self.end = now + self.length;
    }

    pub fn active(&self, now: f64) -> bool {
        now < self.end
    }
}
