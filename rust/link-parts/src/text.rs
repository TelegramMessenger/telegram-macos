use std::borrow::Cow;
use telegram_characters::{cluster_end, extends_the_last, joins_the_last, joins_the_next};

pub(crate) fn is_blank(character: char) -> bool {
    matches!(
        character,
        '\t'..='\r' | ' ' | '\u{85}' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200b}'
            | '\u{2028}' | '\u{2029}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

const DIGIT_ZEROS: [u32; 76] = [
    0x30, 0x660, 0x6f0, 0x7c0, 0x966, 0x9e6, 0xa66, 0xae6, 0xb66, 0xbe6, 0xc66, 0xce6, 0xd66, 0xde6, 0xe50, 0xed0,
    0xf20, 0x1040, 0x1090, 0x17e0, 0x1810, 0x1946, 0x19d0, 0x1a80, 0x1a90, 0x1b50, 0x1bb0, 0x1c40, 0x1c50, 0xa620,
    0xa8d0, 0xa900, 0xa9d0, 0xa9f0, 0xaa50, 0xabf0, 0xff10, 0x104a0, 0x10d30, 0x10d40, 0x11066, 0x110f0, 0x11136,
    0x111d0, 0x112f0, 0x11450, 0x114d0, 0x11650, 0x116c0, 0x116d0, 0x116da, 0x11730, 0x118e0, 0x11950, 0x11bf0,
    0x11c50, 0x11d50, 0x11da0, 0x11f50, 0x16130, 0x16a60, 0x16ac0, 0x16b50, 0x16d70, 0x1ccf0, 0x1d7ce, 0x1d7d8,
    0x1d7e2, 0x1d7ec, 0x1d7f6, 0x1e140, 0x1e2f0, 0x1e4f0, 0x1e5f1, 0x1e950, 0x1fbf0,
];

pub(crate) fn is_digit(character: char) -> bool {
    if character.is_ascii() {
        return character.is_ascii_digit();
    }
    let value = u32::from(character);
    let after = DIGIT_ZEROS.partition_point(|zero| *zero <= value);
    after > 0 && value - DIGIT_ZEROS[after - 1] < 10
}

#[inline]
pub(crate) fn ends_alone(text: &str, end: usize) -> bool {
    match text.as_bytes().get(end) {
        None => true,
        Some(&byte) if byte.is_ascii() => true,
        Some(_) => !text[end..].chars().next().is_some_and(joins_the_last),
    }
}

#[inline]
pub(crate) fn starts_alone(text: &str, start: usize) -> bool {
    match start.checked_sub(1).and_then(|index| text.as_bytes().get(index)) {
        None => true,
        Some(&byte) if byte.is_ascii() => true,
        Some(_) => !text[..start].chars().next_back().is_some_and(joins_the_next),
    }
}

pub(crate) fn cut_at(text: &str, marks: &[char]) -> Option<usize> {
    let bytes = text.as_bytes();
    match marks {
        [a] if a.is_ascii() => {
            let a = *a as u8;
            let mut from = 0;
            while let Some(offset) = bytes[from..].iter().position(|&byte| byte == a) {
                let at = from + offset;
                if starts_alone(text, at) && ends_alone(text, at + 1) {
                    return Some(at);
                }
                from = at + 1;
            }
            None
        }
        [a, b] if a.is_ascii() && b.is_ascii() => {
            let (a, b) = (*a as u8, *b as u8);
            let mut from = 0;
            while let Some(offset) = bytes[from..].iter().position(|&byte| byte == a || byte == b) {
                let at = from + offset;
                if starts_alone(text, at) && ends_alone(text, at + 1) {
                    return Some(at);
                }
                from = at + 1;
            }
            None
        }
        [a, b, c] if a.is_ascii() && b.is_ascii() && c.is_ascii() => {
            let (a, b, c) = (*a as u8, *b as u8, *c as u8);
            let mut from = 0;
            while let Some(offset) = bytes[from..].iter().position(|&byte| byte == a || byte == b || byte == c) {
                let at = from + offset;
                if starts_alone(text, at) && ends_alone(text, at + 1) {
                    return Some(at);
                }
                from = at + 1;
            }
            None
        }
        _ => {
            text.match_indices(marks).map(|(at, _)| at).find(|at| starts_alone(text, *at) && ends_alone(text, at + 1))
        }
    }
}

pub(crate) fn until<'a>(text: &'a str, marks: &[char]) -> &'a str {
    cut_at(text, marks).map_or(text, |at| &text[..at])
}

pub(crate) fn split(text: &str, mark: char) -> impl Iterator<Item = &str> {
    let mut rest = Some(text);
    std::iter::from_fn(move || {
        let part = rest?;
        let at = cut_at(part, &[mark]);
        rest = at.map(|at| &part[at + 1..]);
        Some(at.map_or(part, |at| &part[..at]))
    })
}

pub(crate) fn after<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    let rest = text.strip_prefix(prefix)?;
    ends_alone(text, prefix.len()).then_some(rest)
}

pub(crate) fn without_last_slash(text: &str) -> Option<&str> {
    let rest = text.strip_suffix('/')?;
    starts_alone(text, rest.len()).then_some(rest)
}

pub(crate) fn find(text: &str, pattern: &str) -> Option<usize> {
    if let [target] = pattern.as_bytes() {
        let bytes = text.as_bytes();
        let mut from = 0;
        while let Some(offset) = bytes[from..].iter().position(|&byte| byte == *target) {
            let at = from + offset;
            if is_found_at(text, at + 1) {
                return Some(at);
            }
            from = at + 1;
        }
        return None;
    }
    let step = pattern.len().max(1);
    let mut from = 0;
    while let Some(offset) = text[from..].find(pattern) {
        let at = from + offset;
        if is_found_at(text, at + pattern.len()) {
            return Some(at);
        }
        from = at + step;
    }
    None
}

#[inline]
pub(crate) fn is_found_at(text: &str, end: usize) -> bool {
    match text.as_bytes().get(end) {
        None => true,
        Some(&byte) if byte.is_ascii() => true,
        Some(_) => !text[end..].chars().next().is_some_and(extends_the_last),
    }
}

pub(crate) fn split_found(text: &str, mark: char) -> impl Iterator<Item = &str> {
    let mut rest = Some(text);
    let ascii = mark.is_ascii().then_some(mark as u8);
    std::iter::from_fn(move || {
        let part = rest?;
        let at = if let Some(target) = ascii {
            let bytes = part.as_bytes();
            let mut from = 0;
            loop {
                let Some(offset) = bytes[from..].iter().position(|&byte| byte == target) else {
                    break None;
                };
                let index = from + offset;
                if is_found_at(part, index + 1) {
                    break Some(index);
                }
                from = index + 1;
            }
        } else {
            part.match_indices(mark).map(|(at, _)| at).find(|at| is_found_at(part, at + mark.len_utf8()))
        };
        rest = at.map(|at| &part[at + mark.len_utf8()..]);
        Some(at.map_or(part, |at| &part[..at]))
    })
}

pub(crate) fn replaced_cow<'a>(text: &'a str, mark: char, with: &str) -> Cow<'a, str> {
    let mut parts = split_found(text, mark);
    let first = parts.next().unwrap_or("");
    let Some(second) = parts.next() else {
        return Cow::Borrowed(text);
    };
    let mut out = String::with_capacity(text.len() + with.len());
    out.push_str(first);
    out.push_str(with);
    out.push_str(second);
    for part in parts {
        out.push_str(with);
        out.push_str(part);
    }
    Cow::Owned(out)
}

pub(crate) fn replaced(text: &str, mark: char, with: &str) -> String {
    replaced_cow(text, mark, with).into_owned()
}

pub(crate) fn lowercased_cow(text: &str) -> Cow<'_, str> {
    let bytes = text.as_bytes();
    let Some(first) = bytes.iter().position(|&byte| !byte.is_ascii() || byte.is_ascii_uppercase()) else {
        return Cow::Borrowed(text);
    };
    if bytes[first].is_ascii() && bytes[first..].is_ascii() {
        let mut out = text.to_owned();
        out[first..].make_ascii_lowercase();
        return Cow::Owned(out);
    }
    let mut out = String::with_capacity(text.len());
    out.push_str(&text[..first]);
    for character in text[first..].chars() {
        if character.is_ascii() {
            out.push(character.to_ascii_lowercase());
        } else {
            out.extend(character.to_lowercase());
        }
    }
    Cow::Owned(out)
}

pub(crate) fn lowercased(text: &str) -> String {
    lowercased_cow(text).into_owned()
}

pub(crate) fn eq_lowercased(text: &str, lower: &str) -> bool {
    if text.is_ascii() && lower.is_ascii() {
        return text.eq_ignore_ascii_case(lower);
    }
    text.chars().flat_map(char::to_lowercase).eq(lower.chars())
}

#[inline]
fn hex_value(byte: u8) -> Option<u8> {
    match byte {
        b'0'..=b'9' => Some(byte - b'0'),
        b'a'..=b'f' => Some(byte - b'a' + 10),
        b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    }
}

#[inline]
fn strip_bom(text: &str) -> &str {
    text.strip_prefix('\u{feff}').unwrap_or(text)
}

pub(crate) fn decoded(text: &str) -> String {
    let bytes = text.as_bytes();
    let Some(first) = bytes.iter().position(|&byte| byte == b'%') else {
        return strip_bom(text).to_owned();
    };
    let mut out = Vec::with_capacity(bytes.len());
    out.extend_from_slice(&bytes[..first]);
    let mut index = first;
    while index < bytes.len() {
        if bytes[index] == b'%' {
            let (Some(hi), Some(lo)) = (
                bytes.get(index + 1).copied().and_then(hex_value),
                bytes.get(index + 2).copied().and_then(hex_value),
            ) else {
                return text.to_owned();
            };
            out.push(hi << 4 | lo);
            index += 3;
        } else {
            out.push(bytes[index]);
            index += 1;
        }
    }
    finish_decoded(out, text)
}

pub(crate) fn decoded_value(value: Cow<'_, str>) -> String {
    let bytes = value.as_bytes();
    let Some(first) = bytes.iter().position(|&byte| byte == b'%') else {
        if value.starts_with('\u{feff}') {
            return value['\u{feff}'.len_utf8()..].to_owned();
        }
        return value.into_owned();
    };
    let mut out = Vec::with_capacity(bytes.len());
    out.extend_from_slice(&bytes[..first]);
    let mut index = first;
    while index < bytes.len() {
        if bytes[index] == b'%' {
            if bytes.get(index + 1).is_some_and(u8::is_ascii_alphanumeric) {
                let (Some(hi), Some(lo)) = (
                    bytes.get(index + 1).copied().and_then(hex_value),
                    bytes.get(index + 2).copied().and_then(hex_value),
                ) else {
                    return value.into_owned();
                };
                out.push(hi << 4 | lo);
                index += 3;
                continue;
            }
            out.push(b'%');
            index += 1;
        } else {
            out.push(bytes[index]);
            index += 1;
        }
    }
    finish_decoded(out, &value)
}

fn finish_decoded(out: Vec<u8>, otherwise: &str) -> String {
    match String::from_utf8(out) {
        Ok(value) => match value.strip_prefix('\u{feff}') {
            Some(stripped) => stripped.to_owned(),
            None => value,
        },
        Err(_) => otherwise.to_owned(),
    }
}

pub(crate) fn clamped_number(text: &str) -> i32 {
    let rest = text.trim_start_matches(is_blank);
    let is_negative = rest.starts_with('-');
    let digits = rest.strip_prefix(['-', '+']).map_or(rest, |rest| rest.trim_start_matches(is_blank));
    let limit = i64::from(i32::MAX) + 1;
    let value = digits
        .bytes()
        .take_while(u8::is_ascii_digit)
        .fold(0, |value: i64, digit| (value * 10 + i64::from(digit - b'0')).min(limit));
    let value = if is_negative { -value } else { value };
    i32::try_from(value).unwrap_or(i32::MAX)
}

pub(crate) fn linked_number(text: &str) -> Option<i64> {
    let is_plain = text.len() <= 16 && text.bytes().all(|byte| byte.is_ascii_digit());
    is_plain.then(|| text.parse().ok()).flatten().filter(|value| *value > 0)
}

pub(crate) fn linked_peer(text: &str) -> Option<i64> {
    linked_number(text).filter(|value| *value < 1 << 52)
}

pub(crate) fn duration(text: &str) -> Option<i32> {
    if !text.starts_with(|first: char| first.is_ascii_digit()) {
        return None;
    }
    if let Ok(seconds) = text.parse() {
        return Some(seconds);
    }
    let part = |digits: &str| {
        let is_plain = !digits.is_empty() && digits.bytes().all(|byte| byte.is_ascii_digit());
        is_plain.then(|| digits.parse::<i32>().ok().map(i64::from)).flatten()
    };
    let total = if let Some((minutes, seconds)) = text.split_once(':') {
        (seconds.len() <= 2).then_some(part(minutes)? * 60 + part(seconds)?)?
    } else {
        let mut rest = text;
        let mut total = 0;
        for (unit, length) in [('h', 3600), ('m', 60), ('s', 1)] {
            let end = rest.bytes().take_while(u8::is_ascii_digit).count();
            let suffix = &rest[end..];
            if unit == 's' && end > 0 && suffix.is_empty() {
                total += part(rest)?;
                rest = "";
            } else if let Some(tail) = suffix.strip_prefix(|c: char| c.eq_ignore_ascii_case(&unit)) {
                total += part(&rest[..end])? * length;
                rest = tail;
            }
        }
        rest.is_empty().then_some(total)?
    };
    i32::try_from(total).ok()
}

pub(crate) fn poll_option(text: &str) -> Option<Vec<u8>> {
    let bytes = text.as_bytes();
    if bytes.iter().all(|&byte| byte.is_ascii() && byte != b'\r') {
        let length = bytes.len().div_ceil(4) * 4;
        if length <= 64 {
            let mut buffer = [b'='; 64];
            for (slot, &byte) in buffer.iter_mut().zip(bytes) {
                *slot = match byte {
                    b'-' => b'+',
                    b'_' => b'/',
                    _ => byte,
                };
            }
            return base64(&buffer[..length]);
        }
        let mut units = Vec::with_capacity(length);
        units.extend(bytes.iter().map(|&byte| match byte {
            b'-' => b'+',
            b'_' => b'/',
            _ => byte,
        }));
        units.resize(length, b'=');
        return base64(&units);
    }
    let mut start = 0;
    let mut count = 0;
    while start < text.len() {
        start = cluster_end(text, start);
        count += 1;
    }
    let length = usize::div_ceil(count, 4) * 4;
    let mut units: Vec<u8> = Vec::with_capacity(length);
    let mut characters = text.chars().peekable();
    while units.len() < length {
        let Some(character) = characters.next() else { break };
        let is_free = !characters.peek().copied().is_some_and(extends_the_last);
        units.push(match character {
            '-' if is_free => b'+',
            '_' if is_free => b'/',
            _ => u8::try_from(character).ok()?,
        });
    }
    units.resize(length, b'=');
    base64(&units)
}

fn base64(text: &[u8]) -> Option<Vec<u8>> {
    if text.is_empty() {
        return Some(Vec::new());
    }
    let Some(last) = text.iter().rposition(|byte| *byte != b'=') else {
        return (text.len() >= 4).then(|| vec![0]);
    };
    let used = text.get(..(last + 1).next_multiple_of(4))?;
    let mut out = Vec::with_capacity(used.len() / 4 * 3);
    for (index, chunk) in used.chunks_exact(4).enumerate() {
        let is_last = (index + 1) * 4 == used.len();
        let mut bits = 0;
        for (place, byte) in chunk.iter().enumerate() {
            bits = bits << 6 | if is_last && place > 1 && *byte == b'=' { 0 } else { sextet(*byte)? };
        }
        let [_, first, second, third] = u32::to_be_bytes(bits);
        out.push(first);
        out.extend((chunk[2] != b'=').then_some(second));
        out.extend((chunk[3] != b'=').then_some(third));
    }
    Some(out)
}

fn sextet(byte: u8) -> Option<u32> {
    Some(u32::from(match byte {
        b'A'..=b'Z' => byte - b'A',
        b'a'..=b'z' => byte - b'a' + 26,
        b'0'..=b'9' => byte - b'0' + 52,
        b'+' => 62,
        b'/' => 63,
        _ => return None,
    }))
}
