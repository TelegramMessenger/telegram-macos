use std::collections::VecDeque;
use std::sync::Mutex;

pub const MAX_RATE_MESSAGES: usize = 2000;
pub const MAX_RATE_BYTES: usize = 32 << 20;
pub const MAX_MAIN_BLOCKS: usize = 1024;
pub const MAX_MAIN_BYTES: usize = 64 << 20;
pub const MAX_EVENT_BYTES: usize = 64 << 10;
pub const MAX_PLAIN_MESSAGE_BYTES: usize = 1 << 20;
pub const MAX_RESULT_MESSAGE_BYTES: usize = 4 << 20;
pub const MAX_DIAGS_PER_SECOND: usize = 50;
pub const MAX_PENDING_DIAGS: usize = 32;
pub const MAX_DIAG_KIND_BYTES: usize = 128;
pub const MAX_DIAG_DETAIL_BYTES: usize = 4096;

const MAX_RATE_LIMIT: usize = (i64::MAX as usize) - 1;

pub struct InboundRate {
    max_messages: usize,
    max_bytes: usize,
    start: f64,
    messages: usize,
    bytes: usize,
}

impl Default for InboundRate {
    fn default() -> Self {
        Self::new(MAX_RATE_MESSAGES, MAX_RATE_BYTES)
    }
}

impl InboundRate {
    pub fn new(max_messages: usize, max_bytes: usize) -> Self {
        Self {
            max_messages: max_messages.min(MAX_RATE_LIMIT),
            max_bytes: max_bytes.min(MAX_RATE_LIMIT),
            start: 0.0,
            messages: 0,
            bytes: 0,
        }
    }

    pub fn from_raw(max_messages: i64, max_bytes: i64, start: f64, messages: u64, bytes: u64) -> Option<Self> {
        if !start.is_finite() || start < 0.0 {
            return None;
        }
        let max_messages = usize::try_from(max_messages).ok()?.min(MAX_RATE_LIMIT);
        let max_bytes = usize::try_from(max_bytes).ok()?.min(MAX_RATE_LIMIT);
        let messages = usize::try_from(messages).ok()?;
        let bytes = usize::try_from(bytes).ok()?;
        Some(Self { max_messages, max_bytes, start, messages, bytes })
    }

    pub fn to_raw(&self) -> (i64, i64, f64, u64, u64) {
        (self.max_messages as i64, self.max_bytes as i64, self.start, self.messages as u64, self.bytes as u64)
    }

    pub fn allows(&mut self, size: usize, now: f64) -> bool {
        if !now.is_finite() || now < 0.0 || now < self.start {
            return false;
        }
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

#[derive(Default, Clone, Copy, Debug, PartialEq, Eq)]
pub struct MainBudgetState {
    blocks: usize,
    bytes: usize,
    tripped: bool,
}

impl MainBudgetState {
    pub fn from_raw(blocks: i64, bytes: i64, tripped: u8) -> Option<Self> {
        if tripped > 1 {
            return None;
        }
        let blocks = usize::try_from(blocks).ok()?;
        let bytes = usize::try_from(bytes).ok()?;
        if blocks > MAX_MAIN_BLOCKS || bytes > MAX_MAIN_BYTES {
            return None;
        }
        Some(Self { blocks, bytes, tripped: tripped != 0 })
    }

    pub fn to_raw(&self) -> (i64, i64, u8) {
        (self.blocks as i64, self.bytes as i64, u8::from(self.tripped))
    }

    pub fn take(&mut self, size: usize) -> bool {
        if self.tripped || self.blocks >= MAX_MAIN_BLOCKS || size > MAX_MAIN_BYTES - self.bytes {
            self.tripped = true;
            return false;
        }
        self.blocks += 1;
        self.bytes += size;
        true
    }

    pub fn give(&mut self, size: usize) -> bool {
        if self.blocks == 0 || size > self.bytes {
            self.tripped = true;
            return false;
        }
        self.blocks -= 1;
        self.bytes -= size;
        true
    }

    pub fn trip(&mut self) {
        self.tripped = true;
    }

    pub fn tripped(&self) -> bool {
        self.tripped
    }

    pub fn pending(&self) -> (usize, usize) {
        (self.blocks, self.bytes)
    }
}

#[derive(Default)]
pub struct MainBudget(Mutex<MainBudgetState>);

impl MainBudget {
    pub fn take(&self, size: usize) -> bool {
        let Ok(mut p) = self.0.lock() else { return false };
        p.take(size)
    }

    pub fn give(&self, size: usize) -> bool {
        let Ok(mut p) = self.0.lock() else { return false };
        p.give(size)
    }

    pub fn trip(&self) {
        if let Ok(mut p) = self.0.lock() {
            p.trip();
        }
    }

    pub fn tripped(&self) -> bool {
        self.0.lock().map_or(true, |p| p.tripped())
    }

    pub fn pending(&self) -> Option<(usize, usize)> {
        self.0.lock().ok().map(|p| p.pending())
    }
}

pub struct DiagGate {
    rate: InboundRate,
    pending: usize,
}

impl Default for DiagGate {
    fn default() -> Self {
        Self { rate: InboundRate::new(MAX_DIAGS_PER_SECOND, MAX_RATE_BYTES), pending: 0 }
    }
}

impl DiagGate {
    pub fn from_raw(start: f64, messages: u64, pending: u64) -> Option<Self> {
        let rate = InboundRate::from_raw(MAX_DIAGS_PER_SECOND as i64, MAX_RATE_BYTES as i64, start, messages, 0)?;
        let pending = usize::try_from(pending).ok()?;
        if pending > MAX_PENDING_DIAGS {
            return None;
        }
        Some(Self { rate, pending })
    }

    pub fn to_raw(&self) -> (f64, u64, u64) {
        let (_, _, start, messages, _) = self.rate.to_raw();
        (start, messages, self.pending as u64)
    }

    pub fn admit(&mut self, now: f64) -> bool {
        if !self.rate.allows(0, now) || self.pending >= MAX_PENDING_DIAGS {
            return false;
        }
        self.pending += 1;
        true
    }

    pub fn finish(&mut self) -> bool {
        if self.pending == 0 {
            return false;
        }
        self.pending -= 1;
        true
    }

    pub fn pending(&self) -> usize {
        self.pending
    }
}

pub fn inbound_message_limit(kind: &[u8], is_input_event: bool) -> usize {
    match kind {
        b"event" if is_input_event => MAX_PLAIN_MESSAGE_BYTES,
        b"event" | b"resize" | b"gesture" | b"size" => MAX_EVENT_BYTES,
        b"result" => MAX_RESULT_MESSAGE_BYTES,
        _ => MAX_PLAIN_MESSAGE_BYTES,
    }
}

pub fn allows_inbound_message(kind: &[u8], is_input_event: bool, size: usize) -> bool {
    size > 0 && size <= inbound_message_limit(kind, is_input_event)
}

pub fn message_cost(source_bytes: usize, payload_bytes: usize, nodes: usize) -> Option<usize> {
    let base = source_bytes.max(payload_bytes).checked_mul(4)?;
    let node_cost = nodes.checked_mul(64)?;
    base.checked_add(node_cost)
}

pub fn admitted_message_cost(
    source_bytes: usize,
    payload_bytes: usize,
    nodes: usize,
    minimum_source_bytes: usize,
) -> Option<usize> {
    if source_bytes == 0 || source_bytes < minimum_source_bytes {
        return None;
    }
    let cost = message_cost(source_bytes, payload_bytes, nodes)?;
    (cost <= MAX_MAIN_BYTES).then_some(cost)
}

pub const MAX_HELD_SIZES: usize = 64;

#[derive(Default, Clone, Copy, Debug, PartialEq, Eq)]
pub struct HeldSizesWindow {
    received: i64,
    count: usize,
}

impl HeldSizesWindow {
    pub fn from_raw(received: i64, count: i64) -> Option<Self> {
        if received < 0 {
            return None;
        }
        let count = usize::try_from(count).ok()?;
        if count > MAX_HELD_SIZES || (count as i64) > received {
            return None;
        }
        Some(Self { received, count })
    }

    pub fn to_raw(&self) -> (i64, i64) {
        (self.received, self.count as i64)
    }

    pub fn hold_size(&mut self) -> Option<bool> {
        let next = self.received.checked_add(1)?;
        self.received = next;
        if self.count == MAX_HELD_SIZES {
            Some(true)
        } else {
            self.count += 1;
            Some(false)
        }
    }

    pub fn release_sizes(&mut self, through: i64) -> usize {
        if self.count == 0 {
            return 0;
        }
        let first = self.received - (self.count as i64) + 1;
        if through < first {
            return 0;
        }
        let release = if through >= self.received {
            self.count
        } else {
            (through - first + 1) as usize
        };
        self.count -= release;
        release
    }

    pub fn len(&self) -> usize {
        self.count
    }

    pub fn is_empty(&self) -> bool {
        self.count == 0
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
        if self.sizes.len() == MAX_HELD_SIZES {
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
