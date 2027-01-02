#![forbid(unsafe_code)]

mod text;

use std::borrow::Cow;
use text::Text;

const LIMIT: usize = 4 << 20;
const LO: u64 = 0x0101_0101_0101_0101;
const HI: u64 = 0x8080_8080_8080_8080;

const SPACE: [bool; 256] = {
    let mut table = [false; 256];
    table[9] = true;
    table[10] = true;
    table[11] = true;
    table[12] = true;
    table[13] = true;
    table[b' ' as usize] = true;
    table
};

const NAME_STOP: [bool; 256] = {
    let mut table = SPACE;
    table[b'/' as usize] = true;
    table[b'<' as usize] = true;
    table[b'>' as usize] = true;
    table
};

const KEY_STOP: [bool; 256] = {
    let mut table = SPACE;
    table[b'/' as usize] = true;
    table[b'=' as usize] = true;
    table
};

const ATTR_STOP: [bool; 256] = {
    let mut table = [false; 256];
    table[b'"' as usize] = true;
    table[b'\'' as usize] = true;
    table[b'<' as usize] = true;
    table[b'>' as usize] = true;
    table
};

pub struct Summary {
    pub text: String,
    pub widget: bool,
}

fn bounded(bytes: &[u8]) -> Cow<'_, str> {
    let source = String::from_utf8_lossy(&bytes[..bytes.len().min(LIMIT)]);
    if source.len() > LIMIT {
        Cow::Owned(String::from_utf8_lossy(&source.as_bytes()[..LIMIT]).into_owned())
    } else {
        source
    }
}

#[inline]
fn has_zero_byte(word: u64) -> u64 {
    word.wrapping_sub(LO) & !word & HI
}

fn find_byte(haystack: &[u8], needle: u8) -> Option<usize> {
    let spread = LO * u64::from(needle);
    let mut chunks = haystack.chunks_exact(8);
    let mut offset = 0;
    for chunk in chunks.by_ref() {
        let word = u64::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3], chunk[4], chunk[5], chunk[6], chunk[7]]);
        let mask = has_zero_byte(word ^ spread);
        if mask != 0 {
            return Some(offset + (mask.trailing_zeros() as usize >> 3));
        }
        offset += 8;
    }
    chunks.remainder().iter().position(|&byte| byte == needle).map(|pos| offset + pos)
}

fn find_comment_end(haystack: &[u8]) -> Option<usize> {
    let mut from = 2;
    while from < haystack.len() {
        let offset = find_byte(&haystack[from..], b'>')?;
        let gt = from + offset;
        if haystack[gt - 1] == b'-' && haystack[gt - 2] == b'-' {
            return Some(gt - 2);
        }
        from = gt + 1;
    }
    None
}

fn find_attr_stop(haystack: &[u8]) -> Option<usize> {
    haystack.iter().position(|&byte| ATTR_STOP[byte as usize])
}

fn opens_value(before: &[u8]) -> bool {
    before.iter().rev().find(|&&byte| !SPACE[byte as usize]) == Some(&b'=')
}

fn has_byte_tag(html: &[u8]) -> bool {
    let mut cursor = 0;
    'scan: while let Some(offset) = find_byte(&html[cursor..], b'<') {
        let start = cursor + offset;
        cursor = start + 1;
        let rest = &html[cursor..];
        if let Some(comment) = rest.strip_prefix(b"!--") {
            return find_comment_end(comment).is_some();
        }
        let Some(&first) = rest.first() else { return false };
        if !first.is_ascii_alphabetic() && first != b'!' && first != b'/' {
            continue;
        }
        let Some(offset) = rest[1..].iter().position(|&b| NAME_STOP[b as usize]) else {
            return false;
        };
        let end = 1 + offset;
        let tail = &rest[end..];
        let mut index = 0;
        while let Some(stop) = find_attr_stop(&tail[index..]) {
            index += stop;
            match tail[index] {
                b'"' | b'\'' if !opens_value(&tail[..index]) => index += 1,
                b'"' | b'\'' => {
                    let quote = tail[index];
                    let Some(close) = find_byte(&tail[index + 1..], quote) else {
                        return false;
                    };
                    index += close + 2;
                }
                b'>' => return true,
                _ => {
                    cursor += end + index;
                    continue 'scan;
                }
            }
        }
        return false;
    }
    false
}

pub fn has_markup(bytes: &[u8]) -> bool {
    if bytes.len() < LIMIT {
        return has_byte_tag(bytes);
    }
    next_tag(&bounded(bytes)).is_some()
}

pub fn summarize(bytes: &[u8]) -> Summary {
    let bounded = bounded(bytes);
    let mut html = bounded.as_ref();
    let mut text = Text::default();
    let mut widget = None;
    while let Some(tag) = next_tag(html) {
        text.append(tag.before);
        text.push(' ');
        html = tag.after;
        if widget.is_none() && !tag.before.as_bytes().iter().all(|&b| SPACE[b as usize]) {
            widget = Some(false);
        }
        if tag.name.eq_ignore_ascii_case("script") || tag.name.eq_ignore_ascii_case("style") {
            html = after_block(html, tag.name);
        } else if widget.is_none() && !tag.name.starts_with('!') {
            widget = Some(!tag.name.starts_with('/') && widget_class(tag.attributes));
        }
    }
    text.append(html);
    Summary { text: text.value, widget: widget.unwrap_or(false) }
}

fn space(byte: &u8) -> bool {
    SPACE[*byte as usize]
}

struct Tag<'a> {
    before: &'a str,
    name: &'a str,
    attributes: &'a [u8],
    after: &'a str,
}

fn next_tag(html: &str) -> Option<Tag<'_>> {
    let bytes = html.as_bytes();
    let mut cursor = 0;
    'scan: while let Some(offset) = find_byte(&bytes[cursor..], b'<') {
        let start = cursor + offset;
        let before = &html[..start];
        cursor = start + 1;
        let rest = &html[cursor..];
        let rest_bytes = &bytes[cursor..];
        if let Some(comment) = rest_bytes.strip_prefix(b"!--") {
            let end = find_comment_end(comment)?;
            return Some(Tag { before, name: "!", attributes: &[], after: &rest[3 + end + 3..] });
        }
        let first = *rest_bytes.first()?;
        if !first.is_ascii_alphabetic() && first != b'!' && first != b'/' {
            continue;
        }
        let end = 1 + rest_bytes[1..].iter().position(|&b| NAME_STOP[b as usize])?;
        let (name, tail) = rest.split_at(end);
        let tail_bytes = tail.as_bytes();
        let mut index = 0;
        while let Some(stop) = find_attr_stop(&tail_bytes[index..]) {
            index += stop;
            match tail_bytes[index] {
                b'"' | b'\'' if !opens_value(&tail_bytes[..index]) => index += 1,
                b'"' | b'\'' => {
                    let quote = tail_bytes[index];
                    let close = find_byte(&tail_bytes[index + 1..], quote)?;
                    index += close + 2;
                }
                b'>' => {
                    return Some(Tag { before, name, attributes: &tail_bytes[..index], after: &tail[index + 1..] });
                }
                _ => {
                    cursor += end + index;
                    continue 'scan;
                }
            }
        }
        return None;
    }
    None
}

fn after_block<'a>(html: &'a str, name: &str) -> &'a str {
    let bytes = html.as_bytes();
    let target = name.as_bytes();
    let mut cursor = 0;
    while let Some(offset) = find_byte(&bytes[cursor..], b'<') {
        let pos = cursor + offset + 1;
        if bytes.get(pos) == Some(&b'/') {
            let start = pos + 1;
            if bytes.len() > start + target.len() && bytes[start..start + target.len()].eq_ignore_ascii_case(target) {
                let mut i = start + target.len();
                while let Some(&b) = bytes.get(i) {
                    if SPACE[b as usize] {
                        i += 1;
                    } else {
                        break;
                    }
                }
                if bytes.get(i) == Some(&b'>') {
                    return &html[i + 1..];
                }
            }
            cursor = start;
        } else {
            cursor = pos;
        }
    }
    ""
}

fn trim(mut bytes: &[u8]) -> &[u8] {
    while let Some((&first, rest)) = bytes.split_first() {
        if SPACE[first as usize] {
            bytes = rest;
        } else {
            break;
        }
    }
    bytes
}

fn widget_class(mut attributes: &[u8]) -> bool {
    while let Some((&first, rest)) = attributes.split_first() {
        if KEY_STOP[first as usize] {
            attributes = rest;
            continue;
        }
        let end = attributes.iter().position(|&b| KEY_STOP[b as usize]).unwrap_or(attributes.len());
        let class = end == 5 && attributes[..5].eq_ignore_ascii_case(b"class");
        attributes = trim(&attributes[end..]);
        if let Some(value) = attributes.strip_prefix(b"=") {
            attributes = trim(value);
            if let Some((&quote, value)) = attributes.split_first()
                && matches!(quote, b'"' | b'\'')
            {
                let end = find_byte(value, quote).unwrap_or(value.len());
                if class {
                    return end <= 4096
                        && value[..end]
                            .split(space)
                            .any(|word| word.len() == 6 && word.eq_ignore_ascii_case(b"widget"));
                }
                attributes = value.get(end + 1..).unwrap_or_default();
            } else {
                let end = attributes.iter().position(space).unwrap_or(attributes.len());
                attributes = &attributes[end..];
            }
        }
        if class {
            return false;
        }
    }
    false
}
