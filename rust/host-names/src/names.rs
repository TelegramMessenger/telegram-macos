use crate::labels::{Letter, checked, checked_ascii_bytes, checked_chars};
use crate::mappings::{CAPITALS_IN_PAIRS, MAPPINGS, RUNS};
use crate::punycode::{decoded_into, encoded};
use std::borrow::Cow;
use telegram_characters::{canonical, composed, follows_a_part};

const NAME_UNITS: usize = 2048;
const NAME_BYTES: usize = 253;
const LABEL_BYTES: usize = 63;
const PREFIX: &str = "xn--";
const LOW_LIMIT: u32 = 0x880;
const LOW_UNCHANGED: u8 = 0;
const LOW_IGNORED: u8 = 1;
const LOW_PLUS_ONE: u8 = 2;
const LOW_PLUS_32: u8 = 3;
const LOW_OTHER: u8 = 4;
const MAX_RUN: u32 = RUNS[RUNS.len() - 1].1;
const MAX_MAPPING: u32 = MAPPINGS[MAPPINGS.len() - 1].1;
const MAX_PAIR: u32 = CAPITALS_IN_PAIRS[CAPITALS_IN_PAIRS.len() - 1].1;

const fn is_ignored_u32(value: u32) -> bool {
    matches!(
        value,
        0xAD
            | 0x34F
            | 0x115F..=0x1160
            | 0x17B4..=0x17B5
            | 0x180B..=0x180F
            | 0x200B
            | 0x2060..=0x2064
            | 0x206A..=0x206F
            | 0x3164
            | 0xFE00..=0xFE0F
            | 0xFEFF
            | 0xFFA0
            | 0x1BCA0..=0x1BCA3
            | 0x1D173..=0x1D17A
            | 0xE0100..=0xE01EF
    )
}

const fn build_low_map() -> [u8; (LOW_LIMIT - 0x80) as usize] {
    let mut table = [LOW_UNCHANGED; (LOW_LIMIT - 0x80) as usize];
    let mut v = 0x80u32;
    while v < LOW_LIMIT {
        if is_ignored_u32(v) {
            table[(v - 0x80) as usize] = LOW_IGNORED;
        }
        v += 1;
    }
    let mut i = 0usize;
    while i < MAPPINGS.len() {
        let (first, last, _) = MAPPINGS[i];
        if first >= LOW_LIMIT {
            break;
        }
        let mut cp = if first < 0x80 { 0x80 } else { first };
        let end = if last >= LOW_LIMIT { LOW_LIMIT - 1 } else { last };
        while cp <= end {
            table[(cp - 0x80) as usize] = LOW_OTHER;
            cp += 1;
        }
        i += 1;
    }
    let mut j = 0usize;
    while j < RUNS.len() {
        let (first, last, target) = RUNS[j];
        if first >= LOW_LIMIT {
            break;
        }
        let tag = if target == first + 1 {
            LOW_PLUS_ONE
        } else if target == first + 32 {
            LOW_PLUS_32
        } else {
            LOW_OTHER
        };
        let mut cp = if first < 0x80 { 0x80 } else { first };
        let end = if last >= LOW_LIMIT { LOW_LIMIT - 1 } else { last };
        while cp <= end {
            table[(cp - 0x80) as usize] = tag;
            cp += 1;
        }
        j += 1;
    }
    let mut k = 0usize;
    while k < CAPITALS_IN_PAIRS.len() {
        let (first, last) = CAPITALS_IN_PAIRS[k];
        if first >= LOW_LIMIT {
            break;
        }
        let mut cp = if first < 0x80 { 0x80 } else { first };
        let end = if last >= LOW_LIMIT { LOW_LIMIT - 1 } else { last };
        while cp <= end {
            if (cp - first) % 2 == 0 {
                table[(cp - 0x80) as usize] = LOW_PLUS_ONE;
            }
            cp += 1;
        }
        k += 1;
    }
    table
}

const fn build_runs_bmp() -> [(u8, u8); 256] {
    let mut index = [(0u8, 0u8); 256];
    let mut lo = 0usize;
    let mut hi = 0usize;
    let mut page = 0usize;
    while page < 256 {
        let p_start = (page as u32) << 8;
        let p_end = p_start | 0xFF;
        while lo < RUNS.len() && RUNS[lo].1 < p_start {
            lo += 1;
        }
        if hi < lo {
            hi = lo;
        }
        while hi < RUNS.len() && RUNS[hi].0 <= p_end {
            hi += 1;
        }
        index[page] = (lo as u8, hi as u8);
        page += 1;
    }
    index
}

const fn build_mappings_bmp() -> [(u16, u16); 256] {
    let mut index = [(0u16, 0u16); 256];
    let mut lo = 0usize;
    let mut hi = 0usize;
    let mut page = 0usize;
    while page < 256 {
        let p_start = (page as u32) << 8;
        let p_end = p_start | 0xFF;
        while lo < MAPPINGS.len() && MAPPINGS[lo].1 < p_start {
            lo += 1;
        }
        if hi < lo {
            hi = lo;
        }
        while hi < MAPPINGS.len() && MAPPINGS[hi].0 <= p_end {
            hi += 1;
        }
        index[page] = (lo as u16, hi as u16);
        page += 1;
    }
    index
}

const LOW_MAP: [u8; (LOW_LIMIT - 0x80) as usize] = build_low_map();
const RUNS_BMP: [(u8, u8); 256] = build_runs_bmp();
const RUNS_SMP_START: usize = RUNS_BMP[255].1 as usize;
const MAPPINGS_BMP: [(u16, u16); 256] = build_mappings_bmp();
const MAPPINGS_SMP_START: usize = MAPPINGS_BMP[255].1 as usize;

#[inline]
fn is_ignored(character: char) -> bool {
    is_ignored_u32(u32::from(character))
}

#[inline]
fn replaced(character: char) -> Option<char> {
    let value = u32::from(character);
    if value > MAX_RUN {
        return None;
    }
    if value >= 0x100 && value <= MAX_PAIR {
        let idx = CAPITALS_IN_PAIRS.partition_point(|entry| entry.1 < value);
        if let Some(&(first, last)) = CAPITALS_IN_PAIRS.get(idx)
            && value >= first
            && value <= last
        {
            return ((value - first) % 2 == 0).then(|| char::from_u32(value + 1)).flatten();
        }
    }
    let slice = if value <= 0xFFFF {
        let (lo, hi) = RUNS_BMP[(value >> 8) as usize];
        &RUNS[lo as usize..hi as usize]
    } else {
        &RUNS[RUNS_SMP_START..]
    };
    if slice.is_empty() {
        return None;
    }
    let idx = slice.partition_point(|entry| entry.1 < value);
    let &(first, last, target) = slice.get(idx)?;
    (value >= first && value <= last).then(|| char::from_u32(target + (value - first))).flatten()
}

#[inline]
fn mapped_str(character: char) -> Option<&'static str> {
    let value = u32::from(character);
    if value > MAX_MAPPING {
        return None;
    }
    let slice = if value <= 0xFFFF {
        let (lo, hi) = MAPPINGS_BMP[(value >> 8) as usize];
        &MAPPINGS[lo as usize..hi as usize]
    } else {
        &MAPPINGS[MAPPINGS_SMP_START..]
    };
    if slice.is_empty() {
        return None;
    }
    let idx = slice.partition_point(|entry| entry.1 < value);
    let &(first, last, text) = slice.get(idx)?;
    (value >= first && value <= last).then_some(text)
}

fn is_delimiter(character: char) -> bool {
    character.is_ascii_control()
        || matches!(character, ' ' | '#' | '%' | '/' | ':' | '<' | '>' | '?' | '@' | '[' | '\\' | ']' | '^' | '|')
}

fn finish_mapped(name: &str, mut result: String, start_at: usize, mut has_parts: bool) -> Option<String> {
    for character in name[start_at..].chars() {
        let value = u32::from(character);
        if value < 0x80 {
            result.push(char::from((value as u8).to_ascii_lowercase()));
        } else if value < LOW_LIMIT {
            match LOW_MAP[(value - 0x80) as usize] {
                LOW_UNCHANGED => {
                    let start = result.len();
                    result.push(character);
                    if Letter::of(character).is_none() {
                        has_parts = true;
                        if canonical(&result[start..]) == result[start..] {
                            return None;
                        }
                    } else if !has_parts && follows_a_part(character) {
                        has_parts = true;
                    }
                }
                LOW_PLUS_ONE => {
                    if let Some(replacement) = char::from_u32(value + 1) {
                        result.push(replacement);
                        if !has_parts && follows_a_part(replacement) {
                            has_parts = true;
                        }
                    }
                }
                LOW_PLUS_32 => {
                    if let Some(replacement) = char::from_u32(value + 32) {
                        result.push(replacement);
                        if !has_parts && follows_a_part(replacement) {
                            has_parts = true;
                        }
                    }
                }
                LOW_IGNORED => {}
                _ => {
                    if let Some(replacement) = replaced(character) {
                        if is_delimiter(replacement) {
                            return None;
                        }
                        result.push(replacement);
                        if !has_parts && follows_a_part(replacement) {
                            has_parts = true;
                        }
                    } else if let Some(mapping) = mapped_str(character) {
                        if mapping.contains(is_delimiter) {
                            return None;
                        }
                        result.push_str(mapping);
                        if !has_parts && mapping.chars().any(follows_a_part) {
                            has_parts = true;
                        }
                    }
                }
            }
        } else if value > MAX_RUN {
            if value >= 0xE0100 && value <= 0xE01EF {
                continue;
            }
            let start = result.len();
            result.push(character);
            if Letter::of(character).is_none() {
                has_parts = true;
                if canonical(&result[start..]) == result[start..] {
                    return None;
                }
            }
        } else if let Some(replacement) = replaced(character) {
            if is_delimiter(replacement) {
                return None;
            }
            result.push(replacement);
            if !has_parts && follows_a_part(replacement) {
                has_parts = true;
            }
        } else if let Some(mapping) = mapped_str(character) {
            if mapping.contains(is_delimiter) {
                return None;
            }
            result.push_str(mapping);
            if !has_parts && mapping.chars().any(follows_a_part) {
                has_parts = true;
            }
        } else if !is_ignored(character) {
            let start = result.len();
            result.push(character);
            if Letter::of(character).is_none() {
                has_parts = true;
                if canonical(&result[start..]) == result[start..] {
                    return None;
                }
            } else if !has_parts && follows_a_part(character) {
                has_parts = true;
            }
        }
    }
    if has_parts {
        match composed(&result) {
            Cow::Borrowed(_) => Some(result),
            Cow::Owned(owned) => Some(owned),
        }
    } else {
        Some(result)
    }
}

fn mapped(name: &str) -> Option<Cow<'_, str>> {
    let mut has_parts = false;
    for (at, character) in name.char_indices() {
        let value = u32::from(character);
        if value < 0x80 {
            if (value as u8).is_ascii_uppercase() {
                let mut result = String::with_capacity(name.len());
                result.push_str(&name[..at]);
                return finish_mapped(name, result, at, has_parts).map(Cow::Owned);
            }
        } else if value < LOW_LIMIT {
            if LOW_MAP[(value - 0x80) as usize] == LOW_UNCHANGED {
                if Letter::of(character).is_none() {
                    let end = at + character.len_utf8();
                    if canonical(&name[at..end]) == name[at..end] {
                        return None;
                    }
                    has_parts = true;
                } else if !has_parts && follows_a_part(character) {
                    has_parts = true;
                }
            } else {
                let mut result = String::with_capacity(name.len());
                result.push_str(&name[..at]);
                return finish_mapped(name, result, at, has_parts).map(Cow::Owned);
            }
        } else if value > MAX_RUN {
            if value >= 0xE0100 && value <= 0xE01EF {
                let mut result = String::with_capacity(name.len());
                result.push_str(&name[..at]);
                return finish_mapped(name, result, at, has_parts).map(Cow::Owned);
            }
            if Letter::of(character).is_none() {
                let end = at + character.len_utf8();
                if canonical(&name[at..end]) == name[at..end] {
                    return None;
                }
                has_parts = true;
            }
        } else if replaced(character).is_some() || mapped_str(character).is_some() || is_ignored(character) {
            let mut result = String::with_capacity(name.len());
            result.push_str(&name[..at]);
            return finish_mapped(name, result, at, has_parts).map(Cow::Owned);
        } else if Letter::of(character).is_none() {
            let end = at + character.len_utf8();
            if canonical(&name[at..end]) == name[at..end] {
                return None;
            }
            has_parts = true;
        } else if !has_parts && follows_a_part(character) {
            has_parts = true;
        }
    }
    if has_parts { Some(composed(name)) } else { Some(Cow::Borrowed(name)) }
}

fn check_punycode(code: &str) -> Option<crate::labels::Directions> {
    if code.is_empty() || code.ends_with('-') {
        return None;
    }
    let mut chars = ['\0'; 64];
    let len = decoded_into(code, &mut chars)?;
    let slice = &chars[..len];
    let mut letters = [Letter::of('a')?; 64];
    let mut has_parts = false;
    for (i, &character) in slice.iter().enumerate() {
        let value = u32::from(character);
        if value < 0x80 {
            if (value as u8).is_ascii_uppercase() {
                return None;
            }
            letters[i] = Letter::of(character)?;
        } else if value < LOW_LIMIT {
            if LOW_MAP[(value - 0x80) as usize] != LOW_UNCHANGED {
                return None;
            }
            letters[i] = Letter::of(character)?;
            if !has_parts && follows_a_part(character) {
                has_parts = true;
            }
        } else {
            if replaced(character).is_some() || mapped_str(character).is_some() || is_ignored(character) {
                return None;
            }
            letters[i] = Letter::of(character)?;
            if !has_parts && follows_a_part(character) {
                has_parts = true;
            }
        }
    }
    if has_parts {
        let mut utf8 = [0u8; 256];
        let mut pos = 0usize;
        for &ch in slice {
            let encoded = ch.encode_utf8(&mut utf8[pos..]);
            pos += encoded.len();
        }
        let text = str::from_utf8(&utf8[..pos]).ok()?;
        if composed(text) != text {
            return None;
        }
    }
    checked_chars(slice, &letters[..len])
}

fn to_ascii_plain(name: &str) -> Option<String> {
    let bytes = name.as_bytes();
    if bytes.is_empty() || bytes.len() > NAME_UNITS {
        return None;
    }
    let check_len = if bytes[bytes.len() - 1] == b'.' { bytes.len() - 1 } else { bytes.len() };
    if check_len == 0 || check_len > NAME_BYTES {
        return None;
    }
    let (mut is_right_to_left, mut follows_directions) = (false, true);
    let mut has_upper = false;
    let mut label_has_space = false;
    let mut lower = [0u8; LABEL_BYTES];
    let mut start = 0usize;
    let mut at = 0usize;
    while at <= bytes.len() {
        let is_end = at == bytes.len();
        if !is_end && bytes[at] != b'.' {
            let b = bytes[at];
            label_has_space |= b <= b' ';
            has_upper |= b.is_ascii_uppercase();
            at += 1;
            continue;
        }
        let len = at - start;
        if len == 0 {
            if is_end && start > 0 {
                break;
            }
            return None;
        }
        if len > LABEL_BYTES {
            return None;
        }
        let lb = &bytes[start..at];
        let first = lb[0];
        let last_b = lb[len - 1];
        if first == b'-' || last_b == b'-' {
            return None;
        }
        if lb.len() >= 4
            && lb[2] == b'-'
            && lb[3] == b'-'
        {
            if (lb[0] | 0x20) == b'x' && (lb[1] | 0x20) == b'n' {
                let directions = if has_upper {
                    for (dst, &src) in lower[..len].iter_mut().zip(lb) {
                        *dst = src.to_ascii_lowercase();
                    }
                    let code = str::from_utf8(&lower[PREFIX.len()..len]).ok()?;
                    check_punycode(code)?
                } else {
                    check_punycode(&name[start + PREFIX.len()..at])?
                };
                is_right_to_left |= directions.is_right_to_left;
                follows_directions &= directions.are_valid;
            } else {
                return None;
            }
        } else {
            follows_directions &= !label_has_space && first.is_ascii_alphabetic() && last_b.is_ascii_alphanumeric();
        }
        label_has_space = false;
        start = at + 1;
        at += 1;
    }
    if !(follows_directions || !is_right_to_left) {
        return None;
    }
    if !has_upper {
        return Some(name.to_owned());
    }
    let mut host = String::with_capacity(bytes.len());
    for &b in bytes {
        host.push(char::from(b.to_ascii_lowercase()));
    }
    Some(host)
}

pub fn to_ascii(name: &str) -> Option<String> {
    if name.is_ascii() {
        return to_ascii_plain(name);
    }
    if name.len() > NAME_UNITS && name.encode_utf16().count() > NAME_UNITS {
        return None;
    }
    let name = mapped(name)?;
    let name: &str = &name;
    let (start, last) = name.rsplit_once('.').map_or((None, name), |(start, last)| (Some(start), last));
    let last_label = Some(last).filter(|last| start.is_none() || !last.is_empty());
    let labels = start.into_iter().flat_map(|start| start.split('.')).chain(last_label);
    let mut host = String::with_capacity((name.len() + 24).min(NAME_BYTES + 16));
    let (mut is_right_to_left, mut follows_directions) = (false, true);
    for label in labels {
        let is_ascii = label.is_ascii();
        if is_ascii {
            if label.len() > LABEL_BYTES {
                return None;
            }
            let directions = match label.strip_prefix(PREFIX) {
                Some(code) => check_punycode(code)?,
                None => checked_ascii_bytes(label.as_bytes())?,
            };
            is_right_to_left |= directions.is_right_to_left;
            follows_directions &= directions.are_valid;
            host.push_str(label);
            host.push('.');
            continue;
        }
        if label.chars().count() > LABEL_BYTES {
            return None;
        }
        let start = host.len();
        let directions = checked(label)?;
        is_right_to_left |= directions.is_right_to_left;
        follows_directions &= directions.are_valid;
        host.push_str(PREFIX);
        encoded(label, &mut host)?;
        if host.len() - start > LABEL_BYTES {
            return None;
        }
        host.push('.');
    }
    if !last.is_empty() {
        host.pop();
    }
    let is_short = host.strip_suffix('.').unwrap_or(&host).len() <= NAME_BYTES;
    (!host.is_empty() && is_short && (follows_directions || !is_right_to_left)).then_some(host)
}
