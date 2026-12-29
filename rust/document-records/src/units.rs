const BLOCK: usize = 32;
const WORD: usize = 8;
const EACH_BYTE: u64 = 0x0101_0101_0101_0101;

fn count_block(bytes: &[u8]) -> usize {
    let is_lead = |byte: u8| u8::from(byte & 0xC0 != 0x80) + u8::from(byte >= 0xF0);
    usize::from(bytes.iter().fold(0u8, |count, &byte| count + is_lead(byte)))
}

fn counts_up_to_each_byte(word: u64) -> u64 {
    let is_high = |bit: u32| word << (7 - bit) >> 7 & EACH_BYTE;
    let is_not_ascii = is_high(7);
    let is_inner = is_not_ascii & !is_high(6);
    let is_long = is_not_ascii & is_high(6) & is_high(5) & is_high(4);
    (EACH_BYTE - is_inner + is_long).wrapping_mul(EACH_BYTE)
}

pub(crate) fn units(text: &str) -> usize {
    let blocks = text.as_bytes().chunks(BLOCK);
    blocks.map(count_block).sum()
}

pub(crate) fn is_within(text: &str, limit: usize) -> bool {
    text.len() <= limit || (text.len() <= limit.saturating_mul(3) && units(text) <= limit)
}

#[derive(Clone)]
pub(crate) struct Place<'a> {
    text: &'a str,
    total: usize,
    at: usize,
    units: usize,
}

impl<'a> Place<'a> {
    pub(crate) fn new(text: &'a str) -> Self {
        Self { text, total: units(text), at: 0, units: 0 }
    }

    pub(crate) fn total(&self) -> usize {
        self.total
    }

    pub(crate) fn is_before(&self, index: usize) -> bool {
        self.units <= index
    }

    pub(crate) fn reach(&mut self, index: usize) -> bool {
        let bytes = self.text.as_bytes();
        if self.total == bytes.len() {
            (self.at, self.units) = (index.min(self.total), index.min(self.total));
            return self.units == index;
        }
        if self.units >= index {
            return self.units == index;
        }
        while let Some(block) = bytes[self.at..].first_chunk::<BLOCK>() {
            let units = self.units + count_block(block);
            if units > index {
                break;
            }
            (self.at, self.units) = (self.at + BLOCK, units);
        }
        while let Some(word) = bytes[self.at..].first_chunk() {
            let units = self.units + (counts_up_to_each_byte(u64::from_le_bytes(*word)) >> 56) as usize;
            if units > index {
                break;
            }
            (self.at, self.units) = (self.at + WORD, units);
        }
        let rest = &bytes[self.at..];
        let word =
            rest.first_chunk().copied().unwrap_or_else(|| std::array::from_fn(|at| *rest.get(at).unwrap_or(&0x80)));
        let counts = counts_up_to_each_byte(u64::from_le_bytes(word));
        let left = (index - self.units).min(2 * WORD) as u64;
        let is_past = !((left | 0x80) * EACH_BYTE - counts) & (EACH_BYTE << 7);
        let size = is_past.trailing_zeros() as usize / 8;
        self.units += (u128::from(counts) << 8 >> (8 * size)) as usize & 0xFF;
        self.at = (self.at + size).min(bytes.len());
        self.units == index
    }

    pub(crate) fn offset(&self) -> usize {
        self.at
    }

    pub(crate) fn rest(&self) -> &'a str {
        &self.text[self.at..]
    }
}

pub fn utf16_marks(input: &[u8], maximum: usize, inline: bool, marks: &mut [u8]) -> Option<u32> {
    if maximum > crate::limits::TEXT_UNITS
        || input.len() > maximum * 3
        || marks.len() != input.len().min(maximum).div_ceil(4)
    {
        return None;
    }
    marks.fill(0);
    if input.is_ascii() {
        return (input.len() <= maximum).then_some(input.len() as u32);
    }
    let mut at = 0;
    for (group, bytes) in input.chunks(BLOCK).enumerate() {
        if bytes.is_ascii() {
            at += bytes.len();
        } else if bytes.iter().all(|&b| b < 0xef) {
            at += count_block(bytes);
        } else {
            for (i, &byte) in bytes.iter().enumerate() {
                if byte >= 0xf0 {
                    at += 1;
                    *marks.get_mut(at / 4)? |= 1 << (at % 4 * 2);
                } else if byte == 0xef && input[group * BLOCK + i..].starts_with("\u{fffc}".as_bytes()) {
                    if inline {
                        return None;
                    }
                    *marks.get_mut(at / 4)? |= 2 << (at % 4 * 2);
                }
                at += usize::from(byte & 0xc0 != 0x80);
            }
        }
        if at > maximum {
            return None;
        }
    }
    Some(at as u32)
}
