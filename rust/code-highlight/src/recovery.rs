use std::collections::HashMap;

pub const MAXIMUM_FAILURES: usize = 4096;
const MAXIMUM_LANGUAGE_BYTES: usize = 64;
const KEY_BYTES: usize = 64;

struct Transient {
    attempts: i32,
    until: f64,
    accessed: f64,
    is_lost: bool,
}

#[derive(Default)]
struct Failures {
    times: Vec<f64>,
    until: f64,
}

#[derive(Default)]
pub struct Recovery {
    transient: HashMap<String, Transient>,
    languages: HashMap<String, Failures>,
}

impl Recovery {
    pub fn contains(&self, key: &str, language: &str, now: f64) -> bool {
        self.languages.get(language).is_some_and(|failures| failures.until > now)
            || self.transient.get(key).is_some_and(|failure| failure.until > now)
    }

    pub fn crashed(&mut self, key: &str, language: &str, now: f64) {
        self.transient.remove(key);
        let failures = self.languages.entry(language.to_owned()).or_default();
        failures.times.retain(|time| now - time < 600.0);
        failures.times.push(now);
        failures.until = if failures.times.len() >= 3 { now + 300.0 } else { 0.0 };
        failures.times.drain(..failures.times.len().saturating_sub(3));
    }

    pub fn record_transient(&mut self, key: &str, now: f64) {
        self.transient.retain(|_, failure| now - failure.accessed < 300.0);
        let last = self.transient.get(key);
        let attempts = last.map_or(1, |last| (last.attempts + 1).min(8));
        let until = now + (0.25 * f64::from(1 << (attempts - 1))).min(30.0);
        let is_lost = last.is_some_and(|last| last.is_lost);
        self.transient.insert(key.to_owned(), Transient { attempts, until, accessed: now, is_lost });
        if self.transient.len() > MAXIMUM_FAILURES {
            let oldest = self.transient.iter().min_by(|left, right| left.1.accessed.total_cmp(&right.1.accessed));
            if let Some(oldest) = oldest.map(|(key, _)| key.clone()) {
                self.transient.remove(&oldest);
            }
        }
    }

    pub fn record_loss(&mut self, key: &str, now: f64) -> bool {
        if self.transient.get(key).is_some_and(|last| last.is_lost && now - last.accessed < 300.0) {
            return true;
        }
        self.record_transient(key, now);
        if let Some(failure) = self.transient.get_mut(key) {
            failure.is_lost = true;
        }
        false
    }

    pub fn succeeded(&mut self, key: &str) {
        self.transient.remove(key);
    }

    pub fn step(&mut self, event: &[u8]) -> Option<bool> {
        let (&kind, rest) = event.split_first()?;
        let (time, rest) = rest.split_first_chunk()?;
        let (&count, rest) = rest.split_first()?;
        let (language, rest) = rest.split_at_checked(count.into())?;
        let (&count, key) = rest.split_first()?;
        let now = f64::from_le_bytes(*time);
        if !now.is_finite() || language.len() > MAXIMUM_LANGUAGE_BYTES || key.len() != KEY_BYTES || usize::from(count) != KEY_BYTES {
            return None;
        }
        let (language, key) = (str::from_utf8(language).ok()?, str::from_utf8(key).ok()?);
        match kind {
            0 => return Some(self.contains(key, language, now)),
            1 => self.crashed(key, language, now),
            2 => self.record_transient(key, now),
            3 => return Some(self.record_loss(key, now)),
            4 => self.succeeded(key),
            _ => return None,
        }
        Some(false)
    }
}
