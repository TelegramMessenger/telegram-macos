use crate::limits::{LONGEST_RENDER_SECONDS, SLOW_FRAME_SECONDS};
use crate::source::FailureReason;
use std::collections::{HashMap, HashSet};

pub const FAILURES_BEFORE_POISONED: i32 = 3;
pub const POISON_BASE: f64 = 15.0;
pub const POISON_LIMIT: f64 = 600.0;
pub const SUSPICIONS_PER_STRIKE: i32 = 2;
pub const MAXIMUM_TERMINAL_PAYLOADS: usize = 4096;
const REMEMBERED_CRASHES: usize = 64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChargeKind {
    None,
    Culprit,
    Suspicion,
}

impl ChargeKind {
    pub fn for_error(code: u8) -> Self {
        match code {
            3 | 5 => Self::Culprit,
            1 | 2 => Self::Suspicion,
            _ => Self::None,
        }
    }
}

#[derive(Clone, Copy)]
struct Record {
    strikes: i32,
    blocked_until: f64,
    last_incident: f64,
    suspicions: i32,
    last_crash: i64,
    touched: f64,
}

impl Default for Record {
    fn default() -> Self {
        Self {
            strikes: 0,
            blocked_until: 0.0,
            last_incident: f64::NEG_INFINITY,
            suspicions: 0,
            last_crash: -1,
            touched: 0.0,
        }
    }
}

pub struct RenderPolicy {
    pub record_lifetime: f64,
    pub maximum_records: usize,
    records: HashMap<i64, Record>,
    striking_crashes: Vec<i64>,
    terminal_payloads: HashSet<i64>,
    is_terminal_limit_reached: bool,
}

impl Default for RenderPolicy {
    fn default() -> Self {
        Self {
            record_lifetime: 3600.0,
            maximum_records: 2048,
            records: HashMap::new(),
            striking_crashes: Vec::new(),
            terminal_payloads: HashSet::new(),
            is_terminal_limit_reached: false,
        }
    }
}

impl RenderPolicy {
    #[cfg(test)]
    pub fn record_count(&self) -> usize {
        self.records.len()
    }

    #[cfg(test)]
    pub fn failure_count(&self, key: i64, now: f64) -> i32 {
        self.record(key, now).map_or(0, |record| record.strikes)
    }

    #[cfg(test)]
    pub fn suspicion_count(&self, key: i64, now: f64) -> i32 {
        self.record(key, now).map_or(0, |record| record.suspicions)
    }

    pub fn has_terminal_failure(&self, key: i64) -> bool {
        self.is_terminal(key)
    }

    pub fn is_poisoned(&self, key: i64, now: f64) -> bool {
        if self.is_terminal(key) {
            return true;
        }
        match self.record(key, now) {
            Some(record) if record.strikes >= FAILURES_BEFORE_POISONED => now < record.blocked_until,
            _ => false,
        }
    }

    pub fn charge(
        &mut self,
        kind: ChargeKind,
        key: i64,
        crash: i64,
        activity: &str,
        now: f64,
    ) -> Option<String> {
        match kind {
            ChargeKind::None => None,
            ChargeKind::Culprit => Some(self.record_culprit(key, &format!("while {activity}"))),
            ChargeKind::Suspicion => {
                let is_new = self.update(key, now, |record, _| {
                    let prev = record.last_crash;
                    record.last_crash = crash;
                    prev != crash
                });
                if is_new {
                    Some(self.record_suspicion(key, &format!("while {activity}"), Some(crash), now))
                } else {
                    None
                }
            }
        }
    }

    pub fn record_culprit(&mut self, key: i64, reason: &str) -> String {
        if self.terminal_payloads.len() < MAXIMUM_TERMINAL_PAYLOADS {
            self.terminal_payloads.insert(key);
        } else if !self.terminal_payloads.contains(&key) {
            self.is_terminal_limit_reached = true;
        }
        format!("animation {key} disabled for this session after attributed service failure {reason}")
    }

    pub fn record_suspicion(&mut self, key: i64, reason: &str, crash: Option<i64>, now: f64) -> String {
        let is_strike = self.update(key, now, |record, now| {
            record.last_incident = now;
            record.suspicions += 1;
            if record.suspicions < SUSPICIONS_PER_STRIKE {
                return false;
            }
            record.suspicions = 0;
            true
        });
        if is_strike {
            self.record_failure(
                key,
                &format!("busy in {SUSPICIONS_PER_STRIKE} service crashes, last {reason}"),
                crash,
                now,
            )
        } else {
            format!("animation {key} was busy when the service died, {reason}")
        }
    }

    pub fn record_failure(&mut self, key: i64, reason: &str, crash: Option<i64>, now: f64) -> String {
        let (count, blocked, is_spared) = self.strike(key, crash, now);
        if let Some(blocked) = blocked {
            format!("animation {key} blocked for {} s after {count} failures, last: {reason}", blocked as i64)
        } else {
            let suffix = if is_spared {
                ", only suspected: this crash already struck another animation"
            } else {
                ""
            };
            format!("animation {key} {reason} ({count}){suffix}")
        }
    }

    pub fn record_slow_render(&mut self, key: i64, duration: f64, frames: i32, now: f64) -> Option<String> {
        if frames < 1 || !duration.is_finite() || duration <= SLOW_FRAME_SECONDS * f64::from(frames) {
            return None;
        }
        let ms = (duration.min(LONGEST_RENDER_SECONDS) * 1000.0) as i64;
        Some(self.record_failure(key, &format!("slow render {ms} ms for {frames} frames"), None, now))
    }

    pub fn record_clean_loop(&mut self, key: i64, since: f64, now: f64) {
        let Some(mut record) = self.record(key, now) else {
            return;
        };
        if record.strikes <= 0 || record.last_incident >= since {
            return;
        }
        record.strikes = 0;
        record.blocked_until = 0.0;
        record.touched = now;
        self.records.insert(key, record);
    }

    fn strike(&mut self, key: i64, crash: Option<i64>, now: f64) -> (i32, Option<f64>, bool) {
        let is_spared = crash.is_some_and(|c| self.striking_crashes.contains(&c));
        if !is_spared
            && let Some(c) = crash
        {
            if self.striking_crashes.len() >= REMEMBERED_CRASHES {
                let drop_count = self.striking_crashes.len() - (REMEMBERED_CRASHES - 1);
                self.striking_crashes.drain(..drop_count);
            }
            self.striking_crashes.push(c);
        }
        self.update(key, now, |record, now| {
            record.last_incident = now;
            if is_spared {
                record.suspicions = SUSPICIONS_PER_STRIKE - 1;
                return (record.strikes, None, true);
            }
            record.strikes += 1;
            if record.strikes < FAILURES_BEFORE_POISONED {
                return (record.strikes, None, false);
            }
            let duration = POISON_LIMIT.min(POISON_BASE * 2.0_f64.powi(record.strikes - FAILURES_BEFORE_POISONED));
            record.blocked_until = now + duration;
            (record.strikes, Some(duration), false)
        })
    }

    fn is_terminal(&self, key: i64) -> bool {
        self.is_terminal_limit_reached || self.terminal_payloads.contains(&key)
    }

    fn is_expired(&self, record: Record, now: f64) -> bool {
        now >= record.blocked_until && now - record.touched > self.record_lifetime
    }

    fn record(&self, key: i64, now: f64) -> Option<Record> {
        let record = *self.records.get(&key)?;
        (!self.is_expired(record, now)).then_some(record)
    }

    fn update<T>(&mut self, key: i64, now: f64, change: impl FnOnce(&mut Record, f64) -> T) -> T {
        let mut record = self.record(key, now).unwrap_or_default();
        let result = change(&mut record, now);
        record.touched = now;
        self.records.insert(key, record);
        if self.records.len() > self.maximum_records {
            let lifetime = self.record_lifetime;
            self.records.retain(|_, r| !(now >= r.blocked_until && now - r.touched > lifetime));
            let excess = self.records.len().saturating_sub(self.maximum_records);
            if excess > 0 {
                let mut by_age: Vec<(i64, f64)> = self.records.iter().map(|(&k, r)| (k, r.touched)).collect();
                by_age.sort_by(|a, b| a.1.total_cmp(&b.1));
                for (old_key, _) in by_age.into_iter().take(excess) {
                    self.records.remove(&old_key);
                }
            }
        }
        result
    }
}

pub fn error_outcome(code: u8, open: bool, live: bool, terminal: bool) -> (FailureReason, bool, bool) {
    use FailureReason::{HelperLost, InvalidReply, InvalidRequest, LoadFailed};
    let (mut reason, mut retryable, mut drop) = match code {
        1 | 2 if open => (HelperLost, true, true),
        4 if !open && !live => (HelperLost, true, true),
        1..=3 | 7 => (HelperLost, false, true),
        11 | 15 if !open => (HelperLost, false, true),
        5 => (InvalidReply, false, true),
        6 | 13 if !open => (HelperLost, false, false),
        4 | 12 if !open => (InvalidRequest, false, false),
        0 | 4 | 6 | 11..=15 => (LoadFailed, false, false),
        _ => (LoadFailed, false, true),
    };
    if terminal {
        if reason == HelperLost || (!open && reason == InvalidReply) {
            reason = LoadFailed;
        }
        (retryable, drop) = (false, true);
    }
    (reason, retryable, drop)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strikes_backoff_clean_loop_and_saturation() {
        let mut policy = RenderPolicy::default();
        let mut now = 100.0;
        for _ in 0..FAILURES_BEFORE_POISONED {
            assert!(!policy.is_poisoned(1, now));
            policy.record_failure(1, "failure", None, now);
        }
        for factor in [1.0, 2.0, 4.0, 8.0, 16.0, 32.0, 40.0, 40.0] {
            now += POISON_BASE * factor - 1.0;
            assert!(policy.is_poisoned(1, now));
            now += 1.0;
            assert!(!policy.is_poisoned(1, now));
            policy.record_failure(1, "failure", None, now);
        }
        policy.record_clean_loop(1, now, now);
        assert!(policy.is_poisoned(1, now));
        policy.record_clean_loop(1, now + 1.0, now);
        assert_eq!(policy.failure_count(1, now), 0);

        let mut capped = RenderPolicy::default();
        for key in 0..4096 {
            capped.record_culprit(key, "test");
        }
        assert!(capped.has_terminal_failure(4095));
        assert!(!capped.has_terminal_failure(i64::MAX));
        capped.record_culprit(4096, "test");
        assert!(capped.has_terminal_failure(i64::MAX));
    }

    #[test]
    fn bystanders_one_strike_per_crash_and_bounded_expiration() {
        let mut policy = RenderPolicy::default();
        let mut now = 100.0;
        for _ in 0..3 {
            policy.charge(ChargeKind::Suspicion, 1, 0, "drawing it", now);
        }
        assert_eq!((policy.failure_count(1, now), policy.suspicion_count(1, now)), (0, 1));
        policy.charge(ChargeKind::Suspicion, 2, 1, "drawing it", now);
        policy.charge(ChargeKind::Suspicion, 1, 2, "drawing it", now);
        policy.charge(ChargeKind::Suspicion, 2, 2, "drawing it", now);
        assert_eq!((policy.failure_count(1, now), policy.suspicion_count(1, now)), (1, 0));
        assert_eq!((policy.failure_count(2, now), policy.suspicion_count(2, now)), (0, 1));
        policy.charge(ChargeKind::Suspicion, 2, 3, "drawing it", now);
        assert_eq!(policy.failure_count(2, now), 1);

        let mut bounded = RenderPolicy { record_lifetime: 10.0, maximum_records: 8, ..RenderPolicy::default() };
        for key in 0..40 {
            bounded.record_failure(key, "failure", None, now);
            now += 1.0;
        }
        assert!(bounded.record_count() <= 8);
        assert_eq!((bounded.failure_count(39, now), bounded.failure_count(0, now)), (1, 0));

        let mut usual = RenderPolicy::default();
        for key in 0..2050 {
            usual.record_failure(key, "failure", None, key as f64 / 1000.0);
            assert_eq!(usual.record_count() as i64, (key + 1).min(2048));
        }
        assert_eq!((usual.failure_count(1, 3.0), usual.failure_count(2, 3.0)), (0, 1));
        assert_eq!((usual.failure_count(2049, 3602.0), usual.failure_count(2049, 3602.1)), (1, 0));
    }

    #[test]
    fn slow_render_rejects_invalid_and_strikes_above_threshold() {
        let mut policy = RenderPolicy::default();
        let now = 100.0;
        for duration in [f64::NAN, f64::INFINITY, -5.0, SLOW_FRAME_SECONDS * 2.0] {
            assert!(policy.record_slow_render(1, duration, 2, now).is_none());
        }
        assert!(policy.record_slow_render(1, 9.0, 0, now).is_none());
        assert_eq!(policy.failure_count(1, now), 0);
        assert!(policy.record_slow_render(1, SLOW_FRAME_SECONDS * 2.0 + 0.01, 2, now).is_some());
        assert_eq!(policy.failure_count(1, now), 1);
    }

    #[test]
    fn helper_errors_map_to_reason_retry_and_drop() {
        use FailureReason::{HelperLost as Lost, InvalidReply as Reply, InvalidRequest as Request, LoadFailed as Load};
        let table: [(u8, [(FailureReason, bool, bool); 3]); 14] = [
            (0, [(Load, false, false), (Load, false, false), (Load, false, false)]),
            (1, [(Lost, true, true), (Lost, false, true), (Lost, false, true)]),
            (2, [(Lost, true, true), (Lost, false, true), (Lost, false, true)]),
            (3, [(Lost, false, true), (Lost, false, true), (Lost, false, true)]),
            (4, [(Load, false, false), (Request, false, false), (Lost, true, true)]),
            (5, [(Reply, false, true), (Reply, false, true), (Reply, false, true)]),
            (6, [(Load, false, false), (Lost, false, false), (Lost, false, false)]),
            (7, [(Lost, false, true), (Lost, false, true), (Lost, false, true)]),
            (11, [(Load, false, false), (Lost, false, true), (Lost, false, true)]),
            (12, [(Load, false, false), (Request, false, false), (Request, false, false)]),
            (13, [(Load, false, false), (Lost, false, false), (Lost, false, false)]),
            (14, [(Load, false, false), (Load, false, false), (Load, false, false)]),
            (15, [(Load, false, false), (Lost, false, true), (Lost, false, true)]),
            (16, [(Load, false, true), (Load, false, true), (Load, false, true)]),
        ];
        for (code, [opening, live, dead]) in table {
            for (open, is_live, expected) in [(true, true, opening), (false, true, live), (false, false, dead)] {
                assert_eq!(error_outcome(code, open, is_live, false), expected, "{code} {open} {is_live}");
                let (reason, ..) = expected;
                let reason = if reason == Lost || (!open && reason == Reply) { Load } else { reason };
                assert_eq!(error_outcome(code, open, is_live, true), (reason, false, true), "{code} {open}");
            }
        }
        for (kind, codes) in [(ChargeKind::Culprit, &[3, 5][..]), (ChargeKind::Suspicion, &[1, 2]), (ChargeKind::None, &[0, 4, 6, 7, 11, 12, 13, 14, 15, 16])] {
            assert!(codes.iter().all(|&code| ChargeKind::for_error(code) == kind), "{kind:?}");
        }
    }
}
