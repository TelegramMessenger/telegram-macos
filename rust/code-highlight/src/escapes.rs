struct Member<'a> {
    text: &'a [u8],
    low: Option<u32>,
    high: Option<u32>,
}

struct Members<'a> {
    end: usize,
    inverted: bool,
    list: Vec<Member<'a>>,
}

impl Members<'_> {
    fn is_wide(&self) -> bool {
        self.list.iter().any(|member| member.low.unwrap_or(0) > 127 || member.high.unwrap_or(0) > 127)
    }

    fn is_range(&self, low: u32, high: u32) -> bool {
        matches!(self.list[..], [Member { low: Some(first), high: Some(last), .. }] if (first, last) == (low, high))
    }
}

pub(crate) fn widened(pattern: &[u8]) -> Vec<u8> {
    if !pattern.windows(2).any(|pair| pair == b"\\u") {
        return pattern.to_vec();
    }
    let mut result = Vec::with_capacity(pattern.len());
    let mut position = 0;
    while position < pattern.len() {
        if pattern[position] == b'\\' {
            if let Some((scalar, length)) = scalar(pattern, position) {
                if scalar > 127 {
                    result.extend_from_slice(b"(?:");
                    encode(scalar, &mut result);
                    result.push(b')');
                } else {
                    encode(scalar, &mut result);
                }
                position += length;
            } else {
                result.extend_from_slice(&pattern[position..pattern.len().min(position + 2)]);
                position += 2;
            }
            continue;
        }
        if pattern[position] == b'['
            && let Some((text, end)) = pair(pattern, position).or_else(|| wide(pattern, position))
        {
            result.extend_from_slice(&text);
            position = end;
            continue;
        }
        result.push(pattern[position]);
        position += 1;
    }
    result
}

pub(crate) fn digit(byte: u8) -> Option<u32> {
    char::from(byte).to_digit(16)
}

fn unit(pattern: &[u8], start: usize) -> Option<u32> {
    let text = pattern.get(start..start + 6)?;
    if !text.starts_with(b"\\u") {
        return None;
    }
    text[2..].iter().try_fold(0, |value, &byte| Some(value << 4 | digit(byte)?))
}

fn scalar(pattern: &[u8], start: usize) -> Option<(u32, usize)> {
    let value = unit(pattern, start)?;
    if (0xd800..=0xdbff).contains(&value)
        && let Some(low @ 0xdc00..=0xdfff) = unit(pattern, start + 6)
    {
        return Some((0x10000 + ((value - 0xd800) << 10) + low - 0xdc00, 12));
    }
    Some((value, 6))
}

fn encode(scalar: u32, result: &mut Vec<u8>) {
    let mut byte = |value: u32| {
        const DIGITS: &[u8; 16] = b"0123456789ABCDEF";
        result.extend_from_slice(&[b'\\', b'x', DIGITS[(value >> 4) as usize & 15], DIGITS[value as usize & 15]]);
    };
    let tail = |shift: u32| 0x80 | (scalar >> shift) & 0x3f;
    match scalar {
        0..0x80 => byte(scalar),
        0x80..0x800 => {
            byte(0xc0 | scalar >> 6);
            byte(tail(0));
        }
        0x800..0x10000 => {
            byte(0xe0 | scalar >> 12);
            byte(tail(6));
            byte(tail(0));
        }
        _ => {
            byte(0xf0 | scalar >> 18);
            byte(tail(12));
            byte(tail(6));
            byte(tail(0));
        }
    }
}

fn members(pattern: &[u8], start: usize) -> Option<Members<'_>> {
    let piece = |start: usize| match scalar(pattern, start) {
        Some((scalar, length)) => (Some(scalar), length),
        None => (None, if pattern[start] == b'\\' && start + 1 < pattern.len() { 2 } else { 1 }),
    };
    let mut position = start + 1;
    let inverted = pattern.get(position) == Some(&b'^');
    position += usize::from(inverted);
    let mut list = Vec::new();
    while *pattern.get(position)? != b']' {
        let (low, length) = piece(position);
        let (mut end, mut high) = (position + length, None);
        if pattern.get(end) == Some(&b'-') && pattern.get(end + 1).is_some_and(|&next| next != b']') {
            let (last, length) = piece(end + 1);
            (high, end) = (last, end + 1 + length);
        }
        list.push(Member { text: &pattern[position..end], low, high });
        position = end;
    }
    Some(Members { end: position + 1, inverted, list })
}

fn pair(pattern: &[u8], start: usize) -> Option<(Vec<u8>, usize)> {
    let lead = members(pattern, start).filter(|lead| !lead.inverted)?;
    let end = if lead.is_range(0xd800, 0xdbff) {
        pattern.get(lead.end)?;
        members(pattern, lead.end).filter(|trail| !trail.inverted && trail.is_range(0xdc00, 0xdfff))?.end
    } else if lead.is_range(0xd800, 0xdfff) && pattern[lead.end..].starts_with(b"{2}") {
        lead.end + 3
    } else {
        return None;
    };
    Some((b"(?:[\\xF0-\\xF4][\\x80-\\xBF]{3})".to_vec(), end))
}

fn wide(pattern: &[u8], start: usize) -> Option<(Vec<u8>, usize)> {
    let members = members(pattern, start).filter(Members::is_wide)?;
    let (mut narrow, mut choices) = (Vec::new(), Vec::new());
    for member in &members.list {
        if member.low.unwrap_or(0) <= 127 && member.high.unwrap_or(0) <= 127 {
            narrow.extend_from_slice(member.text);
        } else if let (Some(low), None) = (member.low, member.high) {
            if !choices.is_empty() {
                choices.push(b'|');
            }
            encode(low, &mut choices);
        } else if !members.inverted {
            return None;
        }
    }
    if choices.is_empty() {
        return Some(([b"[^", &narrow[..], b"]"].concat(), members.end));
    }
    let open: &[u8] = if members.inverted { b"(?:(?!" } else { b"(?:" };
    let close: &[u8] = if members.inverted { b")[\\s\\S])" } else { b")" };
    let set = match narrow.first() {
        None => Vec::new(),
        Some(b'^') => [b"[\\", &narrow[..], b"]|"].concat(),
        Some(_) => [b"[", &narrow[..], b"]|"].concat(),
    };
    Some(([open, &set, &choices, close].concat(), members.end))
}
