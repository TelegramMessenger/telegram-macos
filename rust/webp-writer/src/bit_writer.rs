const BUFFERED_BYTES: i32 = 6;

pub struct Writer {
    bytes: Vec<u8>,
    range: u32,
    value: u64,
    delayed: usize,
    count: i32,
}

impl Writer {
    pub fn new() -> Self {
        Self { bytes: Vec::new(), range: 254, value: 0, delayed: 0, count: -8 }
    }

    #[inline]
    pub fn put(&mut self, bit: bool, probability: u8) -> bool {
        let split = (self.range * u32::from(probability)) >> 8;
        self.value += u64::from(if bit { split + 1 } else { 0 });
        self.range = if bit { self.range - split - 1 } else { split };
        let shift = (self.range + 1).leading_zeros() - 24;
        self.range = ((self.range + 1) << shift) - 1;
        self.value <<= shift;
        self.count += shift as i32;
        if self.count > 8 * (BUFFERED_BYTES - 1) {
            self.drain()
        }
        bit
    }

    pub fn flag(&mut self, bit: bool) -> bool {
        self.put(bit, 128)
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

    fn drain(&mut self) {
        while self.count > 0 {
            self.flush();
        }
    }

    fn flush(&mut self) {
        let shift = 8 + self.count;
        let bits = self.value >> shift;
        self.value -= bits << shift;
        self.count -= 8;
        if bits & 255 == 255 {
            self.delayed += 1;
            return;
        }
        let carry = bits & 256 != 0;
        if carry && let Some(byte) = self.bytes.last_mut() {
            *byte = byte.wrapping_add(1)
        }
        if self.delayed != 0 {
            self.bytes.resize(self.bytes.len() + self.delayed, if carry { 0 } else { 255 });
            self.delayed = 0;
        }
        self.bytes.push(bits as u8);
    }

    pub fn finish(mut self) -> Vec<u8> {
        self.drain();
        self.bits(0, (9 - self.count) as usize);
        self.drain();
        self.count = 0;
        self.flush();
        self.bytes
    }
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
