use std::collections::VecDeque;
use std::sync::Mutex;

pub struct InboundRate {
    max_messages: usize,
    max_bytes: usize,
    start: f64,
    messages: usize,
    bytes: usize,
}

impl Default for InboundRate {
    fn default() -> Self {
        Self::new(2000, 32 << 20)
    }
}

impl InboundRate {
    pub fn new(max_messages: usize, max_bytes: usize) -> Self {
        Self {
            max_messages: max_messages.min(i64::MAX as usize),
            max_bytes: max_bytes.min(i64::MAX as usize),
            start: 0.0,
            messages: 0,
            bytes: 0,
        }
    }

    pub fn allows(&mut self, size: usize, now: f64) -> bool {
        if now - self.start >= 1.0 {
            self.start = now;
            self.messages = 0;
            self.bytes = 0;
        }
        self.messages = self.messages.saturating_add(1);
        self.bytes = self.bytes.saturating_add(size);
        self.messages <= self.max_messages && self.bytes <= self.max_bytes
    }
}

#[derive(Default)]
struct Pending {
    blocks: usize,
    bytes: usize,
    tripped: bool,
}

#[derive(Default)]
pub struct MainBudget(Mutex<Pending>);

impl MainBudget {
    pub fn take(&self, size: usize) -> bool {
        let Ok(mut p) = self.0.lock() else { return false };
        if p.tripped || p.blocks >= 1024 || size > (64 << 20) - p.bytes {
            p.tripped = true;
            return false;
        }
        p.blocks += 1;
        p.bytes += size;
        true
    }

    pub fn give(&self, size: usize) -> bool {
        let Ok(mut p) = self.0.lock() else { return false };
        if p.blocks == 0 || size > p.bytes {
            p.tripped = true;
            return false;
        }
        p.blocks -= 1;
        p.bytes -= size;
        true
    }

    pub fn trip(&self) {
        if let Ok(mut p) = self.0.lock() {
            p.tripped = true;
        }
    }

    pub fn tripped(&self) -> bool {
        self.0.lock().map_or(true, |p| p.tripped)
    }

    pub fn pending(&self) -> Option<(usize, usize)> {
        self.0.lock().ok().map(|p| (p.blocks, p.bytes))
    }
}

pub struct HeldSizes<T> {
    received: i64,
    sizes: VecDeque<(i64, T)>,
    answers: Vec<T>,
}

impl<T> Default for HeldSizes<T> {
    fn default() -> Self {
        Self { received: 0, sizes: VecDeque::new(), answers: Vec::new() }
    }
}

impl<T> HeldSizes<T> {
    pub fn is_empty(&self) -> bool {
        self.sizes.is_empty()
    }

    pub fn hold_size(&mut self, message: T) -> Result<(), T> {
        let Some(next) = self.received.checked_add(1) else { return Err(message) };
        if self.sizes.len() == 64 {
            self.sizes.pop_front();
        } else if self.sizes.try_reserve(1).is_err() {
            return Err(message);
        }
        self.received = next;
        self.sizes.push_back((next, message));
        Ok(())
    }

    pub fn hold_answer(&mut self, message: T) -> Result<Option<T>, T> {
        if self.is_empty() {
            return Ok(Some(message));
        }
        if self.answers.try_reserve(1).is_err() {
            return Err(message);
        }
        self.answers.push(message);
        Ok(None)
    }

    pub fn release_sizes(&mut self, through: i64) -> impl Iterator<Item = T> + '_ {
        let count = self.sizes.partition_point(|(n, _)| *n <= through);
        self.sizes.drain(..count).map(|(_, m)| m)
    }

    pub fn release_answers(&mut self) -> Vec<T> {
        if self.is_empty() { std::mem::take(&mut self.answers) } else { Vec::new() }
    }
}
