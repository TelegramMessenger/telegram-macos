pub struct Writer {
    bytes: Vec<u8>,
    range: u32,
    value: u32,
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
        if bit {
            self.value += split + 1;
            self.range -= split + 1
        } else {
            self.range = split
        }
        if self.range < 127 {
            let shift = (self.range + 1).leading_zeros() - 24;
            self.range = ((self.range + 1) << shift) - 1;
            self.value <<= shift;
            self.count += shift as i32;
            if self.count > 0 {
                self.flush()
            }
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
        self.bits(0, (9 - self.count) as usize);
        self.count = 0;
        self.flush();
        self.bytes
    }
}
