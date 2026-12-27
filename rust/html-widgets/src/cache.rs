use std::collections::VecDeque;

#[derive(PartialEq, Eq)]
pub struct Identity<C> {
    pub context: Option<C>,
    pub width: i32,
    pub height: i32,
    pub payload: Vec<u8>,
    pub copy: bool,
    pub can_query: bool,
    pub background_query: bool,
    pub widget_id: Option<i64>,
}

pub struct Cache<K, I, S> {
    entries: VecDeque<(K, I, S)>,
    capacity: usize,
}

impl<K: Eq, I: Eq, S> Cache<K, I, S> {
    pub fn new(capacity: isize) -> Self {
        Self { entries: VecDeque::new(), capacity: capacity.max(0) as usize }
    }

    pub fn newest(&self) -> impl Iterator<Item = (&K, &S)> {
        self.entries.iter().rev().map(|(key, _, state)| (key, state))
    }

    pub fn get(&mut self, key: &K, identity: &I) -> Option<&S> {
        let index = self.entries.iter().position(|(k, i, _)| k == key && i == identity)?;
        let entry = self.entries.remove(index)?;
        self.entries.push_back(entry);
        self.entries.back().map(|e| &e.2)
    }

    pub fn insert(&mut self, key: K, identity: I, state: S) -> Option<S> {
        if self.capacity == 0 {
            return Some(state);
        }
        let old = if let Some(index) = self.entries.iter().position(|e| e.0 == key) {
            self.entries.remove(index)
        } else if self.entries.len() == self.capacity {
            self.entries.pop_front()
        } else {
            None
        };
        self.entries.push_back((key, identity, state));
        old.map(|e| e.2)
    }
}
