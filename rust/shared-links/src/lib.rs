#![forbid(unsafe_code)]

#[derive(Clone, Copy, Debug)]
pub enum Kind<'a> {
    Url,
    Email,
    TextUrl(&'a str),
    Other,
}

#[derive(Clone, Copy, Debug)]
pub struct Mark<'a> {
    pub start: i64,
    pub end: i64,
    pub kind: Kind<'a>,
}

#[derive(Debug, PartialEq)]
pub struct Link {
    pub url: String,
    pub label: String,
    pub is_email: bool,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Span {
    None,
    Bytes(usize, usize),
    Surrogate,
}

enum Step {
    At(usize),
    MidSurrogate,
    OutOfBounds,
}

fn step_utf16(rest: &str, mut units: usize) -> Step {
    let mut tail = rest;
    while units >= 64 {
        let mut bytes = units;
        if bytes > tail.len() {
            return Step::OutOfBounds;
        }
        while !tail.is_char_boundary(bytes) {
            bytes -= 1;
        }
        let prefix = &tail[..bytes];
        let surrogate_pairs = prefix.as_bytes().iter().filter(|&&byte| byte >= 0xf0).count();
        units -= prefix.chars().count() + surrogate_pairs;
        tail = &tail[bytes..];
    }
    if let Some(slice) = tail.as_bytes().get(..units)
        && slice.is_ascii()
    {
        return Step::At(rest.len() - tail.len() + units);
    }
    let mut chars = tail.chars();
    while units != 0 {
        let Some(ch) = chars.next() else {
            return Step::OutOfBounds;
        };
        let len = ch.len_utf16();
        if units < len {
            return Step::MidSurrogate;
        }
        units -= len;
    }
    Step::At(rest.len() - chars.as_str().len())
}

fn utf16_len(text: &str) -> usize {
    if text.is_ascii() {
        return text.len();
    }
    let mut count = 0;
    for &b in text.as_bytes() {
        if (b & 0xc0) != 0x80 {
            count += 1 + usize::from(b >= 0xf0);
        }
    }
    count
}

pub fn byte_ranges(text: &str, ranges: &[(i64, i64)], out: &mut [Span]) -> bool {
    if out.len() < ranges.len() {
        return false;
    }
    if text.is_ascii() {
        let len = text.len();
        for (dst, &(s, e)) in out.iter_mut().zip(ranges) {
            *dst = match (usize::try_from(s), usize::try_from(e)) {
                (Ok(start), Ok(end)) if start < end && end <= len => Span::Bytes(start, end),
                _ => Span::None,
            };
        }
        return true;
    }
    let reversed = matches!(ranges, [first, .., last] if first.0 > last.0);
    let mut pos = 0usize;
    let mut byte_pos = 0usize;
    let mut total_utf16: Option<usize> = None;
    for k in 0..ranges.len() {
        let idx = if reversed { ranges.len() - 1 - k } else { k };
        let (s, e) = ranges[idx];
        let (Ok(start), Ok(end)) = (usize::try_from(s), usize::try_from(e)) else {
            out[idx] = Span::None;
            continue;
        };
        if start >= end || end > text.len() {
            out[idx] = Span::None;
            continue;
        }
        if start < pos {
            pos = 0;
            byte_pos = 0;
        }
        let span = match step_utf16(&text[byte_pos..], start - pos) {
            Step::OutOfBounds => Span::None,
            Step::MidSurrogate => {
                let total = *total_utf16.get_or_insert_with(|| utf16_len(text));
                if end <= total { Span::Surrogate } else { Span::None }
            }
            Step::At(rel_start) => {
                let abs_start = byte_pos + rel_start;
                pos = start;
                byte_pos = abs_start;
                match step_utf16(&text[abs_start..], end - start) {
                    Step::OutOfBounds => Span::None,
                    Step::MidSurrogate => {
                        let total = *total_utf16.get_or_insert_with(|| utf16_len(text));
                        if end <= total { Span::Surrogate } else { Span::None }
                    }
                    Step::At(rel_end) => {
                        let abs_end = abs_start + rel_end;
                        pos = end;
                        byte_pos = abs_end;
                        Span::Bytes(abs_start, abs_end)
                    }
                }
            }
        };
        out[idx] = span;
    }
    true
}

pub fn links(text: &str, marks: &[Mark]) -> Vec<Link> {
    let pairs: Vec<(i64, i64)> = marks.iter().map(|m| (m.start, m.end)).collect();
    let mut spans = vec![Span::None; marks.len()];
    byte_ranges(text, &pairs, &mut spans);
    let mut units: Option<Vec<u16>> = None;
    marks
        .iter()
        .zip(spans)
        .filter_map(|(mark, span)| {
            let label = match span {
                Span::None => None,
                Span::Bytes(a, b) => Some(text[a..b].to_owned()),
                Span::Surrogate => {
                    let u = units.get_or_insert_with(|| text.encode_utf16().collect());
                    let s = usize::try_from(mark.start).ok()?;
                    let e = usize::try_from(mark.end).ok()?;
                    Some(String::from_utf16_lossy(u.get(s..e)?))
                }
            };
            match mark.kind {
                Kind::TextUrl(url) => {
                    let label = label.unwrap_or_else(|| url.to_owned());
                    Some(Link { url: url.to_owned(), label, is_email: false })
                }
                Kind::Url | Kind::Email => {
                    let label = label?;
                    Some(Link { url: label.clone(), label, is_email: matches!(mark.kind, Kind::Email) })
                }
                Kind::Other => None,
            }
        })
        .collect()
}
