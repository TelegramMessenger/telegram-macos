use std::collections::VecDeque;
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};

pub struct Queue<Item> {
    state: Mutex<State<Item>>,
    changed: Condvar,
}

struct State<Item> {
    items: VecDeque<Item>,
    waiting: usize,
    is_closed: bool,
}

impl<Item> Queue<Item> {
    pub fn new() -> Self {
        Self {
            state: Mutex::new(State { items: VecDeque::new(), waiting: 0, is_closed: false }),
            changed: Condvar::new(),
        }
    }

    pub fn put(&self, item: Item) {
        self.lock().items.push_back(item);
        self.changed.notify_one();
    }

    pub fn close(&self) {
        self.lock().is_closed = true;
        self.changed.notify_all();
    }

    pub fn take(&self) -> Option<Item> {
        let mut state = self.lock();
        while state.items.is_empty() && !state.is_closed {
            state.waiting += 1;
            state = self.changed.wait(state).unwrap_or_else(PoisonError::into_inner);
            state.waiting -= 1;
        }
        state.items.pop_front()
    }

    pub fn take_what_nobody_waits_for(&self) -> Option<Item> {
        let mut state = self.lock();
        if state.items.len() > state.waiting { state.items.pop_front() } else { None }
    }

    fn lock(&self) -> MutexGuard<'_, State<Item>> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}
