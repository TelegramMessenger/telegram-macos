const BUFFERED_BYTES: i32 = 6;
const NORM: [u16; 256] = {
    let mut table = [0u16; 256];
    let mut i = 0u32;
    while i < 255 {
        let r = i + 1;
        let shift = r.leading_zeros() - 24;
        let range = (r << shift) - 1;
        table[i as usize] = ((range as u16) << 8) | shift as u16;
        i += 1;
    }
    table
};

pub(crate) struct Sink {
    bytes: Vec<u8>,
    delayed: usize,
}

impl Sink {
    pub fn new() -> Self {
        Self { bytes: Vec::new(), delayed: 0 }
    }

    pub fn with_capacity(capacity: usize) -> Self {
        Self { bytes: Vec::with_capacity(capacity), delayed: 0 }
    }

    #[inline(always)]
    pub fn put(&mut self, state: &mut State, bit: bool, probability: u8) {
        let split = (state.range * u32::from(probability)) >> 8;
        let (value, index) = if bit {
            (state.value + u64::from(split + 1), state.range - 1 - split)
        } else {
            (state.value, split)
        };
        let norm = u32::from(NORM[index as u8 as usize]);
        let shift = norm & 7;
        state.range = norm >> 8;
        state.value = value << shift;
        state.count += shift as i32;
        if state.count > 8 * (BUFFERED_BYTES - 1) {
            (state.value, state.count) = drain_buf(&mut self.bytes, &mut self.delayed, state.value, state.count);
        }
    }

    #[inline(always)]
    pub fn put_half(&mut self, state: &mut State, bit: bool) {
        let split = state.range >> 1;
        let (value, range) = if bit {
            (state.value + u64::from(split + 1), state.range - split)
        } else {
            (state.value, split + 1)
        };
        let shift = u32::from(range < 128);
        state.range = (range << shift) - 1;
        state.value = value << shift;
        state.count += shift as i32;
        if state.count > 8 * (BUFFERED_BYTES - 1) {
            (state.value, state.count) = drain_buf(&mut self.bytes, &mut self.delayed, state.value, state.count);
        }
    }

    #[inline(never)]
    fn drain(&mut self, state: &mut State) {
        (state.value, state.count) = drain_buf(&mut self.bytes, &mut self.delayed, state.value, state.count);
    }

    pub fn finish(mut self, mut state: State) -> Vec<u8> {
        self.drain(&mut state);
        for _ in 0..(9 - state.count) {
            self.put_half(&mut state, false);
        }
        self.drain(&mut state);
        let _ = flush_one(&mut self.bytes, &mut self.delayed, state.value, 0);
        self.bytes
    }
}

#[derive(Clone, Copy)]
pub(crate) struct State {
    range: u32,
    value: u64,
    count: i32,
}

impl State {
    pub const fn new() -> Self {
        Self { range: 254, value: 0, count: -8 }
    }
}

pub struct Writer {
    sink: Sink,
    state: State,
}

impl Writer {
    pub fn new() -> Self {
        Self { sink: Sink::new(), state: State::new() }
    }

    #[inline(always)]
    pub fn put(&mut self, bit: bool, probability: u8) -> bool {
        self.sink.put(&mut self.state, bit, probability);
        bit
    }

    pub fn flag(&mut self, bit: bool) -> bool {
        self.sink.put_half(&mut self.state, bit);
        bit
    }

    pub fn bits(&mut self, value: usize, count: usize) {
        for i in (0..count).rev() {
            self.flag(value >> i & 1 != 0);
        }
    }

    pub fn signed(&mut self, value: i32, count: usize) {
        if self.flag(value != 0) {
            self.bits(value.unsigned_abs() as usize, count);
            self.flag(value < 0);
        }
    }

    #[cfg(test)]
    fn drain(&mut self) {
        self.sink.drain(&mut self.state);
    }

    pub fn finish(self) -> Vec<u8> {
        self.sink.finish(self.state)
    }
}

#[inline(never)]
fn drain_buf(bytes: &mut Vec<u8>, delayed: &mut usize, mut value: u64, mut count: i32) -> (u64, i32) {
    if *delayed == 0 && count > 40 {
        let tail = count - 32;
        let chunk = value >> tail;
        if chunk < (1u64 << 48) {
            let has_ff = (!chunk).wrapping_sub(0x0000_0101_0101_0101) & chunk & 0x0000_8080_8080_8080;
            if has_ff == 0 {
                let out = chunk.to_be_bytes();
                bytes.extend_from_slice(&out[2..]);
                return (value & ((1u64 << tail) - 1), count - 48);
            }
        }
    }
    while count > 0 {
        (value, count) = flush_one(bytes, delayed, value, count);
    }
    (value, count)
}

#[inline(always)]
fn flush_one(bytes: &mut Vec<u8>, delayed: &mut usize, mut value: u64, mut count: i32) -> (u64, i32) {
    let shift = 8 + count;
    let bits = value >> shift;
    value -= bits << shift;
    count -= 8;
    if bits & 255 == 255 {
        *delayed += 1;
        return (value, count);
    }
    let carry = bits & 256 != 0;
    if carry && let Some(byte) = bytes.last_mut() {
        *byte = byte.wrapping_add(1)
    }
    if *delayed != 0 {
        bytes.resize(bytes.len() + *delayed, if carry { 0 } else { 255 });
        *delayed = 0;
    }
    bytes.push(bits as u8);
    (value, count)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn carries_match_a_byte_at_a_time() {
        let mut random = 0x1a25_f7c3u32;
        for length in (1..=96).chain([1024, 65537]) {
            for p in [0, 1, 127, 128, 254, 255, 256u16] {
                let mut buffered = Writer::new();
                let mut immediate = Writer::new();
                for i in 0..length {
                    random = random.wrapping_mul(1664525).wrapping_add(1013904223);
                    let bit = i % 113 < 48 || random >> 31 != 0;
                    let probability = if p == 256 { (random >> 16) as u8 } else { p as u8 };
                    buffered.put(bit, probability);
                    immediate.put(bit, probability);
                    immediate.drain();
                }
                assert_eq!(buffered.finish(), immediate.finish(), "length {length}, probability {p}");
            }
        }
    }
}
