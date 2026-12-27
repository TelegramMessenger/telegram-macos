use crate::files::{Key, Removal};
use std::collections::{HashMap, HashSet};
use std::hash::Hash;
pub const WRITE_DELAY: f64 = 1.;

#[derive(Default)]
pub struct Values<B, V> {
    local: HashMap<Key<B>, V>,
    session: HashMap<Key<B>, V>,
    pending: HashSet<Key<B>>,
    scheduled: bool,
}

impl<B: Eq + Hash + Clone, V> Values<B, V> {
    pub fn local(&mut self, key: Key<B>, read: impl FnOnce() -> V) -> &V {
        self.local.entry(key).or_insert_with(read)
    }

    pub fn session(&self, key: &Key<B>) -> Option<&V> {
        self.session.get(key)
    }

    pub fn set_session(&mut self, key: Key<B>, value: V) {
        self.session.insert(key, value);
    }

    pub fn set_local(&mut self, key: Key<B>, value: V) -> bool {
        self.pending.insert(key.clone());
        self.local.insert(key, value);
        !std::mem::replace(&mut self.scheduled, true)
    }

    pub fn take(&mut self, key: &Key<B>) -> Option<&V> {
        if self.pending.remove(key) { self.local.get(key) } else { None }
    }

    pub fn take_all(&mut self) -> impl Iterator<Item = (Key<B>, &V)> {
        self.scheduled = false;
        self.pending.drain().filter_map(|k| self.local.get(&k).map(|v| (k, v)))
    }

    pub fn forget(&mut self, base: &B, removal: &Removal) {
        let keep = |k: &Key<B>| &k.base != base || !removal.covers(k.message);
        self.local.retain(|k, _| keep(k));
        self.session.retain(|k, _| keep(k));
        self.pending.retain(keep);
    }
}

#[derive(Default)]
pub struct Pruning<B>(HashMap<B, f64>);
impl<B: Hash + Eq> Pruning<B> {
    pub fn start(&mut self, base: B, now: f64) -> bool {
        if self.0.get(&base).is_some_and(|last| now - last < 60.) {
            return false;
        }
        self.0.insert(base, now);
        true
    }
}
