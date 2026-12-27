#![forbid(unsafe_code)]

use std::fmt::Write;
use std::ops::Range;

pub fn encode(text: &str, ranges: &[Range<usize>]) -> Option<String> {
    if ranges.is_empty() {
        return Some(text.to_owned());
    }
    let units: Vec<_> = text.encode_utf16().collect();
    if ranges.iter().any(|r| r.is_empty() || r.end > units.len()) {
        return None;
    }
    let mut order: Vec<_> = (0..ranges.len()).collect();
    order.sort_unstable_by_key(|&i| (ranges[i].start, std::cmp::Reverse(ranges[i].end), i));
    let mut output = String::with_capacity(text.len() + ranges.len() * 13);
    let mut cursor = 0;
    let mut tag = |at: usize, i: usize, prefix: &str| {
        output.extend(
            char::decode_utf16(units[cursor..at].iter().copied())
                .map(|c| c.unwrap_or(char::REPLACEMENT_CHARACTER)),
        );
        cursor = at;
        write!(output, "{prefix}{i}>").ok()
    };
    let mut stack: Vec<usize> = Vec::new();
    for i in order {
        let r = &ranges[i];
        while let Some(&j) = stack.last() {
            if ranges[j].end > r.start {
                if r.end > ranges[j].end {
                    return None;
                }
                break;
            }
            tag(ranges[j].end, j, "</f")?;
            stack.pop();
        }
        tag(r.start, i, "<f")?;
        stack.push(i);
    }
    for i in stack.into_iter().rev() {
        tag(ranges[i].end, i, "</f")?;
    }
    output.extend(
        char::decode_utf16(units[cursor..].iter().copied())
            .map(|c| c.unwrap_or(char::REPLACEMENT_CHARACTER)),
    );
    Some(output)
}

fn tag(bytes: &[u8]) -> Option<(bool, usize, usize)> {
    let closing = bytes.first() == Some(&b'/');
    let mut i = usize::from(closing);
    if bytes.get(i) != Some(&b'f') {
        return None;
    }
    i += 1;
    let mut index = 0;
    for _ in 0..3 {
        let digit = *bytes.get(i)?;
        if !digit.is_ascii_digit() {
            return None;
        }
        index = index * 10 + usize::from(digit - b'0');
        i += 1;
        if bytes.get(i) == Some(&b'>') {
            return Some((closing, index, i + 1));
        }
    }
    None
}

pub fn decode(marked: &str, count: usize) -> Option<(String, Vec<Range<usize>>)> {
    if count > 1000 {
        return None;
    }
    let mut ranges = vec![usize::MAX..usize::MAX; count];
    let mut stack = Vec::new();
    let mut text = String::with_capacity(marked.len());
    let mut length = 0;
    let mut start = 0;
    let mut closed = 0;
    for (at, _) in marked.match_indices('<') {
        let Some((closing, index, size)) = tag(&marked.as_bytes()[at + 1..]) else {
            continue;
        };
        let range = ranges.get_mut(index)?;
        let chunk = &marked[start..at];
        text.push_str(chunk);
        length += chunk.encode_utf16().count();
        if closing {
            if stack.pop() != Some(index) || range.start >= length {
                return None;
            }
            range.end = length;
            closed += 1;
        } else {
            if range.start != usize::MAX {
                return None;
            }
            range.start = length;
            stack.push(index);
        }
        start = at + 1 + size;
    }
    if closed != count {
        return None;
    }
    text.push_str(&marked[start..]);
    Some((text, ranges))
}
