use std::ops::Range;

use super::entities::{self, HASH_SEED, hash_step};
use crate::{Refused, letters, names, scan::find};

pub(super) const STEPS_PER_BYTE: usize = 64;
pub(super) const BYTES_PER_ITEM: usize = 32;
pub(super) const LEAST_STEPS: usize = 65_536;

pub(super) struct Budget {
    limit: usize,
    pub(super) steps: usize,
}

impl Budget {
    pub(super) fn new(size: usize) -> Self {
        Self { limit: LEAST_STEPS.max(size * STEPS_PER_BYTE), steps: 0 }
    }

    pub(super) fn spend(&mut self, steps: usize) -> Result<(), Refused> {
        self.steps += steps;
        if self.steps > self.limit {
            return Err(Refused);
        }
        Ok(())
    }
}

pub(super) fn is_blank(byte: u8) -> bool {
    byte == b' ' || byte == b'\t'
}

pub(super) fn is_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t' | b'\n' | b'\r')
}

pub(super) fn trimmed(bytes: &[u8], range: Range<usize>) -> Range<usize> {
    let part = &bytes[range.clone()];
    let Some(first) = part.iter().position(|&byte| !is_space(byte)) else {
        return range.end..range.end;
    };
    let last = part.iter().rposition(|&byte| !is_space(byte)).unwrap_or(first);
    range.start + first..range.start + last + 1
}

pub(super) fn run_end(bytes: &[u8], start: usize, mark: u8) -> usize {
    find(bytes, start, |byte| byte != mark).unwrap_or(bytes.len())
}

pub(super) fn starts_with(bytes: &[u8], index: usize, text: &[u8]) -> bool {
    bytes.get(index..).is_some_and(|rest| rest.starts_with(text))
}

pub(super) fn escaped(bytes: &[u8], index: usize) -> Option<u8> {
    let &next = bytes.get(index + 1)?;
    (bytes[index] == b'\\' && next.is_ascii_punctuation()).then_some(next)
}

pub(super) fn after_letter(bytes: &[u8], index: usize) -> usize {
    index + 1 + usize::from(escaped(bytes, index).is_some())
}

pub(super) fn reference(bytes: &[u8], index: usize) -> Option<(Decoded, usize)> {
    const HEX_DIGITS: usize = 7;
    const DIGITS: usize = 8;
    if bytes[index] != b'&' {
        return None;
    }
    if *bytes.get(index + 1)? != b'#' {
        const LONGEST_NAME: usize = 31;
        let rest = &bytes[index + 1..];
        let limit = rest.len().min(LONGEST_NAME);
        let mut length = 0;
        let mut hash = HASH_SEED;
        while length < limit {
            let byte = rest[length];
            if !byte.is_ascii_alphanumeric() {
                break;
            }
            hash = hash_step(hash, byte);
            length += 1;
        }
        if length < 2 || rest.get(length) != Some(&b';') {
            return None;
        }
        return Some((named_with_hash(&rest[..length], hash)?, index + length + 2));
    }
    let is_hex = bytes.get(index + 2).is_some_and(|byte| byte | 0x20 == b'x');
    let (start, radix, limit) = match is_hex {
        true => (index + 3, 16, HEX_DIGITS),
        false => (index + 2, 10, DIGITS),
    };
    let mut value = 0;
    let mut end = start;
    while end < start + limit {
        let digit = bytes.get(end).and_then(|&byte| char::from(byte).to_digit(radix));
        let Some(digit) = digit else { break };
        value = value * radix + digit;
        end += 1;
    }
    if end == start || bytes.get(end) != Some(&b';') {
        return None;
    }
    let letter = char::from_u32(value).filter(|&letter| letter != '\0');
    Some((Decoded::Letter(letter.unwrap_or(char::REPLACEMENT_CHARACTER)), end + 1))
}

pub(super) enum Decoded {
    Letter(char),
    Text(&'static str),
}

pub(super) fn named(name: &[u8]) -> Option<Decoded> {
    let mut hash = HASH_SEED;
    for &byte in name {
        hash = hash_step(hash, byte);
    }
    named_with_hash(name, hash)
}

#[inline]
fn named_with_hash(name: &[u8], hash: u32) -> Option<Decoded> {
    if name.len() <= names::LONGEST
        && let Some(letter) = names::letter(name)
    {
        return Some(Decoded::Letter(letter));
    }
    entities::lookup_with_hash(name, hash).map(Decoded::Text)
}

pub(super) fn push_reference(output: &mut Vec<u8>, decoded: Decoded) {
    match decoded {
        Decoded::Letter(letter) => push_letter(output, letter),
        Decoded::Text(text) => output.extend_from_slice(text.as_bytes()),
    }
}

pub(super) fn push_letter(output: &mut Vec<u8>, letter: char) {
    output.extend_from_slice(letter.encode_utf8(&mut [0; 4]).as_bytes());
}

pub(super) fn push_decoded(output: &mut Vec<u8>, bytes: &[u8], range: Range<usize>) {
    let mut index = range.start;
    while let Some(mark) = bytes[index..range.end].iter().position(|&byte| byte == b'&') {
        output.extend_from_slice(&bytes[index..index + mark]);
        index += mark;
        match reference(bytes, index) {
            Some((decoded, end)) if end <= range.end => {
                push_reference(output, decoded);
                index = end;
            }
            _ => {
                output.push(b'&');
                index += 1;
            }
        }
    }
    output.extend_from_slice(&bytes[index..range.end]);
}

pub(super) fn push_unescaped(output: &mut Vec<u8>, bytes: &[u8], range: Range<usize>) -> Range<usize> {
    let start = output.len();
    push_decoded(output, bytes, range);
    let Some(first) = output[start..].iter().position(|&byte| byte == b'\\') else {
        return start..output.len();
    };
    let mut kept = start + first;
    let mut index = kept;
    while index < output.len() {
        index += usize::from(escaped(output, index).is_some());
        output[kept] = output[index];
        kept += 1;
        index += 1;
    }
    output.truncate(kept);
    start..kept
}

pub(super) fn letter_before(bytes: &[u8], index: usize) -> char {
    letters::letter_before(bytes, index).unwrap_or('\n')
}

pub(super) fn letter_at(bytes: &[u8], index: usize) -> char {
    letters::letter_at(bytes, index).unwrap_or('\n')
}
