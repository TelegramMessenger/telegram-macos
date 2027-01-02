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
    let value = u32::from(character);
    let after = DIGIT_ZEROS.partition_point(|zero| *zero <= value);
    after > 0 && value - DIGIT_ZEROS[after - 1] < 10
}

pub(crate) fn ends_alone(text: &str, end: usize) -> bool {
    !text[end..].chars().next().is_some_and(joins_the_last)
}

pub(crate) fn starts_alone(text: &str, start: usize) -> bool {
    !text[..start].chars().next_back().is_some_and(joins_the_next)
}

pub(crate) fn cut_at(text: &str, marks: &[char]) -> Option<usize> {
    text.match_indices(marks).map(|(at, _)| at).find(|at| starts_alone(text, *at) && ends_alone(text, at + 1))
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
    text.match_indices(pattern).map(|(at, _)| at).find(|at| is_found_at(text, at + pattern.len()))
}

fn is_found_at(text: &str, end: usize) -> bool {
    !text[end..].chars().next().is_some_and(extends_the_last)
}

pub(crate) fn split_found(text: &str, mark: char) -> impl Iterator<Item = &str> {
    let mut rest = Some(text);
    std::iter::from_fn(move || {
        let part = rest?;
        let at = part.match_indices(mark).map(|(at, _)| at).find(|at| is_found_at(part, at + 1));
        rest = at.map(|at| &part[at + 1..]);
        Some(at.map_or(part, |at| &part[..at]))
    })
}

pub(crate) fn replaced(text: &str, mark: char, with: &str) -> String {
    split_found(text, mark).collect::<Vec<_>>().join(with)
}

pub(crate) fn lowercased(text: &str) -> String {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    text.chars().flat_map(char::to_lowercase).collect()
}

pub(crate) fn decoded(text: &str) -> String {
    decoded_or(text, text)
}

pub(crate) fn decoded_value(value: &str) -> String {
    let mut parts = value.split('%');
    let mut codes = parts.next().unwrap_or("").to_owned();
    for part in parts {
        let is_code = part.starts_with(|next: char| next.is_ascii_alphanumeric());
        codes.push_str(if is_code { "%" } else { "%25" });
        codes.push_str(part);
    }
    decoded_or(&codes, value)
}

fn decoded_or(codes: &str, otherwise: &str) -> String {
    decoded_bytes(codes)
        .and_then(|bytes| String::from_utf8(bytes).ok())
        .map(|value| value.strip_prefix('\u{feff}').map(str::to_owned).unwrap_or(value))
        .unwrap_or_else(|| otherwise.to_owned())
}

fn decoded_bytes(text: &str) -> Option<Vec<u8>> {
    let mut bytes = text.bytes();
    let mut out = Vec::with_capacity(text.len());
    let nibble = |byte: Option<u8>| char::from(byte?).to_digit(16);
    while let Some(byte) = bytes.next() {
        out.push(if byte == b'%' {
            u8::try_from(nibble(bytes.next())? << 4 | nibble(bytes.next())?).ok()?
        } else {
            byte
        });
    }
    Some(out)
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
