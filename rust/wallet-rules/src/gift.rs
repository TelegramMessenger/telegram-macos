use crate::Refusal;
use std::collections::{HashMap, HashSet};
use std::sync::Mutex;
use telegram_characters::canonical;

pub type Holds = HashMap<String, i64>;

#[derive(Default)]
pub struct Offers {
    active: Mutex<HashSet<String>>,
}

pub struct Operation<'a> {
    offers: &'a Offers,
    key: String,
}

impl Offers {
    pub fn begin(
        &self,
        account: i64,
        scope: &str,
        holds: &mut Holds,
        mut now: impl FnMut() -> i32,
    ) -> Option<Operation<'_>> {
        holds.retain(|_, until| *until > i64::from(now()));
        let key = format!("{account}:{scope}");
        let identity = canonical(&key);
        if holds.keys().any(|k| canonical(k) == identity) {
            return None;
        }
        let mut active = self.active.lock().unwrap_or_else(|e| e.into_inner());
        active.insert(identity.into_owned()).then_some(())?;
        Some(Operation { offers: self, key })
    }
}

impl Operation<'_> {
    pub fn hold(&self, holds: &mut Holds, until: Option<i32>) {
        let identity = canonical(&self.key);
        holds.retain(|key, _| canonical(key) != identity);
        if let Some(until) = until {
            holds.insert(self.key.clone(), until.into());
        }
    }

    pub fn finish(self, holds: &mut Holds) {
        self.hold(holds, None);
    }
}

impl Drop for Operation<'_> {
    fn drop(&mut self) {
        let mut active = self.offers.active.lock().unwrap_or_else(|e| e.into_inner());
        active.remove(canonical(&self.key).as_ref());
    }
}

#[derive(Hash, PartialEq, Eq)]
pub struct Intent {
    account: i64,
    slug: String,
    amount: i64,
    duration: i32,
}

impl Intent {
    pub fn new(account: i64, slug: &str, amount: i64, duration: i32) -> Self {
        Self { account, slug: canonical(slug).into_owned(), amount, duration }
    }
}

#[derive(Default)]
pub struct RequestIds {
    entries: HashMap<Intent, (i64, f64)>,
}

impl RequestIds {
    pub fn forget(&mut self, intent: &Intent) {
        self.entries.remove(intent);
    }

    pub fn get(&mut self, intent: Intent, date: f64, generate: impl FnOnce() -> i64) -> Result<i64, Refusal> {
        if let Some(&(id, _)) = self.entries.get(&intent) {
            return Ok(id);
        }
        if !date.is_finite() {
            return Err(Refusal::InvalidDate);
        }
        let id = generate();
        if id <= 0 {
            return Err(Refusal::InvalidRequestId);
        }
        if self.entries.len() >= 128 {
            let oldest = self.entries.values().map(|&(_, time)| time).fold(f64::INFINITY, f64::min);
            if self.entries.values().filter(|&&(_, time)| time == oldest).count() != 1 {
                return Err(Refusal::AmbiguousOldest);
            }
            self.entries.retain(|_, (_, time)| *time != oldest);
        }
        self.entries.insert(intent, (id, date));
        Ok(id)
    }
}
