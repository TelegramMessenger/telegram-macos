use std::ops::{Add, Mul};

const BLOCK: usize = 64;

#[derive(Clone, Copy)]
pub struct Text<'a> {
    pub bytes: &'a [u8],
    pub place: usize,
}

pub fn is_space(byte: u8) -> bool {
    (byte == b' ') | (byte.wrapping_sub(b'\t') < 5)
}

impl Text<'_> {
    pub fn skip_comment(&mut self) -> Option<()> {
        if self.bytes.get(self.place) == Some(&b'#') {
            self.place += self.bytes[self.place..].iter().position(|byte| matches!(byte, b'\n' | b'\r'))?;
        }
        Some(())
    }

    fn skip_spaces(&mut self) -> Option<u8> {
        loop {
            self.skip_comment()?;
            let byte = *self.bytes.get(self.place)?;
            if !is_space(byte) {
                return Some(byte);
            }
            self.place += 1;
        }
    }

    pub fn number(&mut self, most: usize) -> Option<usize> {
        self.skip_spaces()?;
        let digits = self.bytes[self.place..].iter().take_while(|byte| byte.is_ascii_digit());
        let mut count = 0;
        let mut value = 0;
        for digit in digits {
            value = value * 10 + usize::from(digit - b'0');
            if value > most {
                return None;
            }
            count += 1;
        }
        self.place += count;
        (count > 0).then_some(value)
    }
}

#[derive(Clone, Copy)]
pub enum Kind {
    Bits,
    Numbers { most: usize },
}

#[derive(Default)]
pub struct Samples {
    values: Vec<u16>,
    used: usize,
    filled: usize,
}

impl Text<'_> {
    pub fn read<'b>(&mut self, samples: &'b mut Samples, count: usize, kind: Kind) -> Option<&'b [u16]> {
        let Samples { values, used, filled } = samples;
        values.resize(count + BLOCK, 0);
        values.copy_within(*used..*filled, 0);
        *filled -= *used;
        while *filled < count {
            let output = values[*filled..].first_chunk_mut()?;
            let found = match kind {
                Kind::Bits => self.bits(output),
                Kind::Numbers { .. } if *filled == 0 => 0,
                Kind::Numbers { most: 0..1000 } => self.numbers::<u16, 3>(output),
                Kind::Numbers { .. } => self.numbers::<u32, 5>(output),
            };
            if found == 0 {
                output[0] = match kind {
                    Kind::Bits => self.bit()?,
                    Kind::Numbers { most } => self.number(most)? as u16,
                };
            }
            *filled += found.max(1);
        }
        *used = count;
        Some(&values[..count])
    }

    pub fn row_offsets(&self, width: usize, height: usize, is_cancelled: crate::IsCancelled) -> Option<Vec<usize>> {
        let mut offsets = Vec::with_capacity(height);
        offsets.push(self.place);
        let mut left = width;
        let mut previous = 0;
        for (i, bytes) in self.bytes[self.place..].as_chunks::<BLOCK>().0.iter().enumerate() {
            if i % 1024 == 0 && is_cancelled() {
                return None;
            }
            if bytes.contains(&b'#') {
                break;
            }
            let digits = mask(&bytes.map(|byte| u8::from(byte.is_ascii_digit())));
            let mut ends = !digits & (digits << 1 | previous);
            previous = digits >> 63;
            while ends.count_ones() as usize >= left {
                for _ in 1..left {
                    ends &= ends - 1;
                }
                offsets.push(self.place + i * BLOCK + ends.trailing_zeros() as usize);
                if offsets.len() == height {
                    return Some(offsets);
                }
                ends &= ends - 1;
                left = width;
            }
            left -= ends.count_ones() as usize;
        }
        Some(Vec::new())
    }

    fn bit(&mut self) -> Option<u16> {
        let byte = self.skip_spaces()?;
        self.place += 1;
        is_bit(byte).then_some(u16::from(byte & 1))
    }

    fn bits(&mut self, output: &mut [u16; BLOCK]) -> usize {
        let Some(bytes) = self.bytes[self.place..].first_chunk::<BLOCK>() else {
            return 0;
        };
        if bytes.iter().fold(true, |are_bits, byte| are_bits & is_bit(*byte)) {
            *output = bytes.map(|byte| u16::from(byte & 1));
            self.place += BLOCK;
            return BLOCK;
        }
        if !bytes.iter().fold(true, |are_known, byte| are_known & (is_bit(*byte) | is_space(*byte))) {
            return 0;
        }
        let mut count = 0;
        for byte in bytes {
            output[count % BLOCK] = u16::from(byte & 1);
            count += usize::from(is_bit(*byte));
        }
        self.place += BLOCK;
        count
    }

    fn numbers<Value, const DIGITS: usize>(&mut self, output: &mut [u16; BLOCK]) -> usize
    where
        Value: Copy + From<u16> + Into<u32> + Add<Output = Value> + Mul<Output = Value>,
    {
        let Some(bytes) = self.bytes.get(self.place - DIGITS - 1..self.place + BLOCK) else {
            return 0;
        };
        let lane = |back: usize| bytes[DIGITS + 1 - back..].iter();
        let mut values = [Value::from(0); BLOCK];
        let mut joined = [u8::MAX; BLOCK];
        for back in 1..=DIGITS {
            let scale = Value::from(10u16.pow(back as u32 - 1));
            for ((value, joined), byte) in values.iter_mut().zip(&mut joined).zip(lane(back)) {
                let digit = byte.wrapping_sub(b'0');
                *joined &= if digit < 10 { u8::MAX } else { 0 };
                *value = *value + Value::from(u16::from(digit & *joined)) * scale;
            }
        }
        let mut others = [0; BLOCK];
        let mut strange = 0;
        for ((other, byte), (joined, digit)) in others.iter_mut().zip(lane(0)).zip(joined.iter().zip(lane(DIGITS + 1)))
        {
            *other = u8::from(!byte.is_ascii_digit());
            strange |= *other & (u8::from(!is_space(*byte)) | joined & u8::from(digit.is_ascii_digit()));
        }
        for value in values {
            strange |= u8::from(value.into() > u32::from(u16::MAX));
        }
        if strange != 0 {
            return 0;
        }
        let others = mask(&others);
        let mut ends = others & !others << 1;
        let count = ends.count_ones() as usize;
        for output in output.iter_mut().take(count) {
            *output = values[ends.trailing_zeros() as usize % BLOCK].into() as u16;
            ends &= ends.wrapping_sub(1);
        }
        self.place += BLOCK - others.leading_zeros() as usize;
        count
    }
}

fn is_bit(byte: u8) -> bool {
    byte >> 1 == b'0' >> 1
}

fn mask(flags: &[u8; BLOCK]) -> u64 {
    flags.as_chunks().0.iter().enumerate().fold(0, |mask, (index, flags)| {
        mask | (u64::from_le_bytes(*flags).wrapping_mul(0x0102_0408_1020_4080) >> 56) << (index * 8)
    })
}
