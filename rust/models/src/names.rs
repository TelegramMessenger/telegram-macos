use crate::error::Error;
use std::collections::HashSet;

#[inline]
fn is_control_byte(byte: u8) -> bool {
    byte < 0x20 || byte == 0x7f
}

#[inline]
fn is_control(character: char) -> bool {
    let value = u32::from(character);
    if value < 0x80 {
        return value < 0x20 || value == 0x7f;
    }
    if value >= 0xe0000 {
        return value <= 0xeff7f && {
            let low = value & 0xff;
            low == 0x01 || (0x20..=0x7f).contains(&low)
        };
    }
    if value < 0x600 {
        return value <= 0x9f || value == 0xad;
    }
    if value >= 0x2000 && value <= 0x206f {
        return matches!(value, 0x200b..=0x200f | 0x202a..=0x202e | 0x2060..=0x2064 | 0x2066..=0x206f);
    }
    matches!(
        value,
        0x600..=0x605
            | 0x61c
            | 0x6dd
            | 0x70f
            | 0x890..=0x891
            | 0x8e2
            | 0x180e
            | 0xfeff
            | 0xfff9..=0xfffb
            | 0x110bd
            | 0x110cd
            | 0x13430..=0x1343f
            | 0x1bca0..=0x1bca3
            | 0x1d173..=0x1d17a
    )
}

#[inline]
fn is_blank(character: char) -> bool {
    let value = u32::from(character);
    if value < 0x80 {
        return value == 0x20 || (0x9..=0xd).contains(&value);
    }
    matches!(value, 0x85 | 0xa0 | 0x1680 | 0x2000..=0x200b | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000)
}

#[inline]
fn last_segment(raw: &str) -> &str {
    let bytes = raw.as_bytes();
    let mut end = bytes.len();
    while end > 0 && matches!(bytes[end - 1], b'/' | b'\\') {
        end -= 1;
    }
    let mut start = end;
    while start > 0 && !matches!(bytes[start - 1], b'/' | b'\\') {
        start -= 1;
    }
    &raw[start..end]
}

#[inline]
fn truncate_to_bytes(source: &str, max_bytes: usize) -> &str {
    if source.len() <= max_bytes {
        return source;
    }
    let mut end = max_bytes;
    while !source.is_char_boundary(end) {
        end -= 1;
    }
    &source[..end]
}

#[inline]
fn trim_blanks(text: &str) -> &str {
    if text.is_ascii() {
        let bytes = text.as_bytes();
        let mut start = 0;
        while start < bytes.len() && bytes[start] == b' ' {
            start += 1;
        }
        let mut end = bytes.len();
        while end > start && bytes[end - 1] == b' ' {
            end -= 1;
        }
        return &text[start..end];
    }
    text.trim_matches(is_blank)
}

fn strip_controls(leaf: &str) -> Option<String> {
    let bytes = leaf.as_bytes();
    for (at, &byte) in bytes.iter().enumerate() {
        if byte >= 0x80 {
            for (offset, character) in leaf[at..].char_indices() {
                if is_control(character) {
                    let split = at + offset;
                    let mut out = String::with_capacity(leaf.len() - character.len_utf8());
                    out.push_str(&leaf[..split]);
                    for rest in leaf[split + character.len_utf8()..].chars() {
                        if !is_control(rest) {
                            out.push(rest);
                        }
                    }
                    return Some(out);
                }
            }
            return None;
        }
        if is_control_byte(byte) {
            let mut out = String::with_capacity(leaf.len() - 1);
            out.push_str(&leaf[..at]);
            for rest in leaf[at + 1..].chars() {
                if !is_control(rest) {
                    out.push(rest);
                }
            }
            return Some(out);
        }
    }
    None
}

fn format_suffix(mut number: usize, buf: &mut [u8; 21]) -> &str {
    let mut pos = buf.len();
    loop {
        pos -= 1;
        buf[pos] = b'0' + (number % 10) as u8;
        number /= 10;
        if number == 0 {
            break;
        }
    }
    pos -= 1;
    buf[pos] = b'_';
    std::str::from_utf8(&buf[pos..]).unwrap_or("")
}

fn sanitize_core(raw: &str, max_bytes: usize) -> Option<String> {
    let leaf = last_segment(raw);
    match strip_controls(leaf) {
        None => {
            let trimmed = trim_blanks(leaf);
            if trimmed.is_empty() {
                return None;
            }
            Some(truncate_to_bytes(trimmed, max_bytes).to_owned())
        }
        Some(mut cleaned) => {
            let trimmed_len = cleaned.trim_end_matches(is_blank).len();
            cleaned.truncate(trimmed_len);
            let leading = cleaned.len() - cleaned.trim_start_matches(is_blank).len();
            if leading == cleaned.len() {
                return None;
            }
            if leading == 0 {
                let end = truncate_to_bytes(&cleaned, max_bytes).len();
                cleaned.truncate(end);
                return Some(cleaned);
            }
            Some(truncate_to_bytes(&cleaned[leading..], max_bytes).to_owned())
        }
    }
}

pub fn sanitize(raw: &str, fallback: &str, max_bytes: usize) -> String {
    if max_bytes == 0 {
        return String::new();
    }
    sanitize_core(raw, max_bytes).unwrap_or_else(|| truncate_to_bytes(fallback, max_bytes).to_owned())
}

pub fn unique(raw: &str, used: &mut HashSet<String>, max_bytes: usize) -> Result<String, Error> {
    if max_bytes == 0 {
        return Err(Error::TooComplex);
    }
    let name = sanitize_core(raw, max_bytes).unwrap_or_else(|| {
        let fallback = format!("clip_{}", used.len());
        truncate_to_bytes(&fallback, max_bytes).to_owned()
    });
    if name.is_empty() {
        return Err(Error::TooComplex);
    }
    if used.insert(name.clone()) {
        return Ok(name);
    }
    let trimmed = trim_blanks(&name);
    let mut buf = [0u8; 21];
    let mut candidate = String::with_capacity(max_bytes.min(trimmed.len().saturating_add(buf.len())));
    for number in 2..=used.len() + 2 {
        let suffix = format_suffix(number, &mut buf);
        if suffix.len() > max_bytes {
            break;
        }
        let prefix = truncate_to_bytes(trimmed, max_bytes - suffix.len());
        candidate.clear();
        candidate.push_str(prefix);
        candidate.push_str(suffix);
        if !used.contains(candidate.as_str()) {
            used.insert(candidate.clone());
            return Ok(candidate);
        }
    }
    Err(Error::TooComplex)
}
