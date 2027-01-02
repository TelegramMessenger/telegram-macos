use crate::numbers::{self, decimal, is_space};
use std::ops::Range;

pub struct ByteCursor<'a> {
    pub bytes: &'a [u8],
    pub end: usize,
    pub offset: usize,
}

fn array8(bytes: &[u8]) -> [u8; 8] {
    let mut out = [0u8; 8];
    out.copy_from_slice(bytes);
    out
}

#[inline(always)]
fn has_byte(word: u64, byte: u8) -> bool {
    let pattern = word ^ (u64::from(byte) * 0x0101_0101_0101_0101);
    pattern.wrapping_sub(0x0101_0101_0101_0101) & !pattern & 0x8080_8080_8080_8080 != 0
}

pub const fn key(word: &[u8]) -> u64 {
    if word.len() > 8 {
        return 0;
    }
    let mut key = 0u64;
    let mut index = 0;
    while index < word.len() {
        if word[index] == 0 {
            return 0;
        }
        key = key << 8 | word[index] as u64;
        index += 1;
    }
    key
}

impl<'a> ByteCursor<'a> {
    pub fn new(bytes: &'a [u8], offset: usize) -> ByteCursor<'a> {
        ByteCursor { bytes, end: bytes.len(), offset }
    }

    pub fn within(bytes: &'a [u8], range: Range<usize>) -> ByteCursor<'a> {
        ByteCursor { bytes, end: range.end.min(bytes.len()), offset: range.start }
    }

    pub fn is_at_end(&self) -> bool {
        self.offset >= self.end
    }

    pub fn line(&mut self) -> Option<Range<usize>> {
        let mut comment = None;
        self.line_with_comment(&mut comment)
    }

    #[inline(always)]
    pub fn line_with_comment(&mut self, comment: &mut Option<usize>) -> Option<Range<usize>> {
        if self.is_at_end() {
            return None;
        }
        let start = self.offset;
        let mut index = start;
        while index < self.end {
            while index + 8 <= self.end {
                let word = u64::from_le_bytes(array8(&self.bytes[index..index + 8]));
                if has_byte(word, 10) || has_byte(word, 13) || has_byte(word, 35) {
                    break;
                }
                index += 8;
            }
            if index >= self.end {
                break;
            }
            let byte = self.bytes[index];
            if byte <= 35 {
                if byte == 10 || byte == 13 {
                    break;
                }
                if byte == 35 && comment.is_none() {
                    *comment = Some(index);
                }
            }
            index += 1;
        }
        self.offset = index;
        if self.offset < self.end && self.bytes[self.offset] == 13 {
            self.offset += 1;
        }
        if self.offset < self.end && self.bytes[self.offset] == 10 {
            self.offset += 1;
        }
        Some(start..index)
    }

    #[inline(always)]
    pub fn word_in(&mut self, limit: usize) -> Option<Range<usize>> {
        let mut index = self.offset;
        while index < limit && is_space(self.bytes[index]) {
            index += 1;
        }
        let start = index;
        while index < limit && !is_space(self.bytes[index]) {
            index += 1;
        }
        self.offset = index;
        (start < index).then_some(start..index)
    }

    pub fn word(&mut self) -> Option<Range<usize>> {
        self.word_in(self.end)
    }

    pub fn key_of(&self, word: Range<usize>) -> u64 {
        key(&self.bytes[word])
    }

    pub fn integer(&self, range: Range<usize>) -> Option<i64> {
        let negative = !range.is_empty() && self.bytes[range.start] == b'-';
        let digits = if negative { range.start + 1..range.end } else { range.clone() };
        if (1..=18).contains(&digits.len()) {
            let mut value: i64 = 0;
            let mut clean = true;
            for index in digits {
                let digit = self.bytes[index].wrapping_sub(b'0');
                if digit >= 10 {
                    clean = false;
                    break;
                }
                value = value * 10 + i64::from(digit);
            }
            if clean {
                return Some(if negative { -value } else { value });
            }
        }
        numbers::swift_integer(&self.bytes[range])
    }

    #[inline(always)]
    pub fn float_in(&mut self, limit: usize) -> Option<f32> {
        let start = self.offset;
        while self.offset < limit && is_space(self.bytes[self.offset]) {
            self.offset += 1;
        }
        if let Some(value) = decimal(self.bytes, &mut self.offset, limit)
            && value.to_bits() & 0x1fff_ffff != 0x1000_0000
            && (value == 0.0 || value.abs() >= 1e-30)
        {
            return Some(value as f32);
        }
        self.offset = start;
        let word = self.word_in(limit)?;
        numbers::swift_float(&self.bytes[word])
    }

    #[inline(always)]
    pub fn double_in(&mut self, limit: usize) -> Option<f64> {
        let start = self.offset;
        while self.offset < limit && is_space(self.bytes[self.offset]) {
            self.offset += 1;
        }
        if let Some(value) = decimal(self.bytes, &mut self.offset, limit) {
            return Some(value);
        }
        self.offset = start;
        let word = self.word_in(limit)?;
        numbers::swift_double(&self.bytes[word])
    }
}

pub(crate) fn without_byte_order_mark(bytes: &[u8]) -> &[u8] {
    bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes)
}
