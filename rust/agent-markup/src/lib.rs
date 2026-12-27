#![forbid(unsafe_code)]

use std::ops::Range;

struct Utf16Cursor<'a> {
    rest: &'a str,
    ascii: bool,
    split_surrogate: bool,
}

impl Utf16Cursor<'_> {
    fn append(&mut self, mut units: usize, output: &mut String) -> Option<()> {
        if units == 0 {
            return Some(());
        }
        if self.ascii {
            let (part, rest) = self.rest.split_at_checked(units)?;
            output.push_str(part);
            self.rest = rest;
            return Some(());
        }
        if self.split_surrogate {
            output.push(char::REPLACEMENT_CHARACTER);
            units -= 1;
            self.split_surrogate = false;
        }
        let mut chars = self.rest.chars();
        while units > 0 {
            let before = chars.as_str();
            let width = chars.next()?.len_utf16();
            if width > units {
                output.push_str(&self.rest[..self.rest.len() - before.len()]);
                output.push(char::REPLACEMENT_CHARACTER);
                self.split_surrogate = true;
                self.rest = chars.as_str();
                return Some(());
            }
            units -= width;
        }
        output.push_str(&self.rest[..self.rest.len() - chars.as_str().len()]);
        self.rest = chars.as_str();
        Some(())
    }
}

fn write_tag(output: &mut String, prefix: &str, index: usize) {
    output.push_str(prefix);
    if index < 1000 {
        let digit = |n: usize| char::from(b'0' + (n % 10) as u8);
        if index >= 100 {
            output.push(digit(index / 100));
        }
        if index >= 10 {
            output.push(digit(index / 10));
        }
        output.push(digit(index));
    } else {
        output.push_str(&index.to_string());
    }
    output.push('>');
}

pub fn encode(text: &str, ranges: &[Range<usize>]) -> Option<String> {
    if ranges.is_empty() {
        return Some(text.to_owned());
    }
    let units = utf16_len(text);
    if ranges.iter().any(|r| r.is_empty() || r.end > units) {
        return None;
    }
    let mut order: Vec<_> = (0..ranges.len()).collect();
    order.sort_unstable_by_key(|&i| (ranges[i].start, std::cmp::Reverse(ranges[i].end), i));
    let mut output = String::with_capacity(text.len() + ranges.len() * 13);
    let mut source = Utf16Cursor {
        rest: text,
        ascii: text.len() == units,
        split_surrogate: false,
    };
    let mut cursor = 0;
    let mut tag = |at: usize, i: usize, prefix: &str| {
        source.append(at - cursor, &mut output)?;
        cursor = at;
        write_tag(&mut output, prefix, i);
        Some(())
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
    if source.split_surrogate {
        output.push(char::REPLACEMENT_CHARACTER);
    }
    output.push_str(source.rest);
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

fn utf16_len(text: &str) -> usize {
    if text.is_ascii() {
        return text.len();
    }
    text.bytes()
        .map(|b| usize::from(b & 0xc0 != 0x80) + usize::from(b >= 0xf0))
        .sum()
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
    let mut cursor = 0;
    while cursor < marked.len() {
        if marked.as_bytes()[cursor] != b'<' {
            cursor += match marked[cursor..].find('<') {
                Some(offset) => offset,
                None => break,
            };
        }
        let at = cursor;
        cursor += 1;
        let Some((closing, index, size)) = tag(&marked.as_bytes()[cursor..]) else {
            continue;
        };
        cursor += size;
        let range = ranges.get_mut(index)?;
        let chunk = &marked[start..at];
        if !chunk.is_empty() {
            text.push_str(chunk);
            length += utf16_len(chunk);
        }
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
        start = cursor;
    }
    if closed != count {
        return None;
    }
    text.push_str(&marked[start..]);
    Some((text, ranges))
}
