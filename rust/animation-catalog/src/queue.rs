use std::collections::{HashMap, HashSet};
use telegram_characters::canonical;

#[derive(Default)]
pub struct DownloadQueue {
    pending: Vec<String>,
    failures: HashMap<String, (u32, f64)>,
}

#[derive(Debug, PartialEq)]
pub enum Next {
    Idle,
    Retry(f64),
    Ready,
    Start(String),
}

impl DownloadQueue {
    pub fn pending(&self) -> &[String] {
        &self.pending
    }

    pub fn request(&mut self, names: Vec<String>, urgent: bool) {
        let mut seen: HashSet<String> = if urgent {
            HashSet::new()
        } else {
            self.pending.iter().map(|name| canonical(name).into_owned()).collect()
        };
        let mut unique: Vec<_> = names
            .into_iter()
            .filter(|name| seen.insert(canonical(name).into_owned()))
            .collect();
        if urgent {
            unique.extend(
                self.pending
                    .drain(..)
                    .filter(|name| !seen.contains(canonical(name).as_ref())),
            );
            self.pending = unique;
        } else {
            self.pending.extend(unique);
        }
    }

    pub fn remove_ready(&mut self, names: &[String]) {
        let ready: HashSet<_> = names.iter().map(|name| canonical(name)).collect();
        self.pending.retain(|name| !ready.contains(&canonical(name)));
    }

    fn backoff(count: u32) -> f64 {
        (15.0 * 2f64.powi(count.saturating_sub(1).min(6) as i32)).min(600.0)
    }

    pub fn next_index(&self, now: f64) -> Option<usize> {
        self.pending.iter().position(|name| {
            self.failures
                .get(canonical(name).as_ref())
                .is_none_or(|&(count, at)| now - at >= Self::backoff(count))
        })
    }

    pub fn retry_delay(&self, now: f64) -> Option<f64> {
        self.pending
            .iter()
            .filter_map(|name| self.failures.get(canonical(name).as_ref()))
            .map(|&(count, at)| at + Self::backoff(count) - now)
            .reduce(f64::min)
            .map(|delay| delay.max(1.0))
    }

    pub fn next(&mut self, now: f64, retry_now: f64, start: bool) -> Next {
        match self.next_index(now) {
            Some(index) if start => Next::Start(self.pending.remove(index)),
            Some(_) => Next::Ready,
            None => self.retry_delay(retry_now).map_or(Next::Idle, Next::Retry),
        }
    }

    pub fn succeed(&mut self, name: &str) {
        self.failures.remove(canonical(name).as_ref());
    }

    pub fn fail(&mut self, names: Vec<String>, now: f64) {
        for name in names {
            let key = canonical(&name).into_owned();
            let failure = self.failures.entry(key.clone()).or_insert((0, now));
            *failure = (failure.0.saturating_add(1), now);
            if !self.pending.iter().any(|name| canonical(name) == key.as_str()) {
                self.pending.push(name);
            }
        }
    }

    pub fn fail_pending(&mut self, now: f64) {
        for name in &self.pending {
            let failure = self.failures.entry(canonical(name).into_owned()).or_insert((0, now));
            *failure = (failure.0.saturating_add(1), now);
        }
    }

    pub fn forget_failures(&mut self) {
        self.failures.clear();
    }
}
