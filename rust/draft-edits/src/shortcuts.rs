use super::{Draft, Edits, Mark, marks};
use std::collections::HashMap;
use std::ops::Range;
use telegram_characters::{cluster_end, joins_the_last};

#[derive(Default)]
pub struct Shortcuts {
    table: HashMap<Vec<u16>, Vec<u16>>,
    starts: [u64; 2],
}

impl<'a> FromIterator<(&'a str, &'a str)> for Shortcuts {
    fn from_iter<T: IntoIterator<Item = (&'a str, &'a str)>>(pairs: T) -> Self {
        let mut result = Self::default();
        for (alias, emoji) in pairs {
            if let Some(&first) = alias.as_bytes().first().filter(|b| b.is_ascii()) {
                result.starts[first as usize / 64] |= 1 << (first % 64);
            }
            if !emoji.is_empty() {
                result.table.insert(alias.encode_utf16().collect(), emoji.encode_utf16().collect());
            }
        }
        result
    }
}

fn separator(c: char) -> bool {
    c.is_whitespace() || c == '\u{200b}'
}

fn trimmed(text: &str) -> &str {
    let text = text.trim_start_matches(separator);
    let text = text.trim_end_matches(separator);
    if !text.chars().next_back().is_some_and(joins_the_last) {
        return text;
    }
    let mut pos = 0;
    let mut end = 0;
    while pos < text.len() {
        let next = cluster_end(text, pos);
        let prefix = text[pos..next].find(separator).unwrap_or(next - pos);
        if prefix > 0 {
            end = pos + prefix;
        }
        pos = next;
    }
    &text[..end]
}

pub fn expand_shortcuts(text: &str, marks: &[Mark], selection: Range<usize>, shortcuts: &Shortcuts) -> Draft {
    let text = if marks.is_empty() { trimmed(text) } else { text };
    let mut source: Vec<_> = text.encode_utf16().collect();
    if marks.is_empty() {
        replace_lines(&mut source);
    }
    let mut protected: Vec<_> = marks
        .iter()
        .filter(|m| m.literal() && m.start < m.end && m.start >= 0)
        .map(|m| m.start as usize..m.end as usize)
        .collect();
    if source.len() <= 16384 && source.contains(&96) {
        literals(&source, &mut protected);
    }
    protected.sort_unstable_by_key(|r| r.start);
    let mut ranges = protected.into_iter().peekable();
    let mut edits = Edits::default();
    let mut start = 0;
    for token in source.split(|&u| space(u) || u == 0x200b) {
        let end = start + token.len();
        if token.len() >= 2 {
            let first = token[0] as usize;
            if (first >= 128 || shortcuts.starts[first / 64] & (1 << (first % 64)) != 0)
                && let Some(emoji) = shortcuts.table.get(token)
            {
                while ranges.peek().is_some_and(|r| r.end <= start) {
                    ranges.next();
                }
                if ranges.peek().is_none_or(|r| r.start >= end) {
                    edits.push(&source, start..end, emoji.iter().copied(), None);
                }
            }
        }
        start = end + 1;
    }
    let mut marks = marks.to_vec();
    marks.sort_by_key(|m| (m.kind, m.start));
    if edits.changes.is_empty() {
        let len = source.len();
        return Draft {
            text: String::from_utf16_lossy(&source),
            selection: if marks.is_empty() { len..len } else { selection },
            marks,
        };
    }
    edits.finish(&source, marks::normalize(marks, source.len()), false)
}

fn space(unit: u16) -> bool {
    matches!(unit, 9..=13 | 32 | 0x85 | 0xa0 | 0x1680 | 0x2000..=0x200a | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000)
}

fn trailing(units: &[u16], at: usize) -> bool {
    units.get(at).is_some_and(|&u| space(u) || matches!(u, 46 | 44 | 58 | 63 | 33 | 59))
}

fn is_grapheme_extend(c: char) -> bool {
    if !joins_the_last(c) {
        return false;
    }
    let zwj_sequence = format!("👩{c}\u{200d}💻");
    cluster_end(&zwj_sequence, 0) == zwj_sequence.len()
}

fn replace_lines(units: &mut [u16]) {
    for i in 0..units.len() {
        if units[i] == 0x2028 {
            let next = char::decode_utf16(units[i + 1..].iter().copied()).next().and_then(Result::ok);
            if !next.is_some_and(is_grapheme_extend) {
                units[i] = 10;
            }
        }
    }
}

fn literals(source: &[u16], ranges: &mut Vec<Range<usize>>) {
    let mut units: Vec<_> = source.iter().map(|&u| if u == 0xfffc { 10 } else { u }).collect();
    replace_lines(&mut units);
    let len = units.len();
    let mut runs = vec![0usize; len + 1];
    let mut closers = Vec::new();
    for i in (0..len).rev() {
        if units[i] == 96 {
            runs[i] = runs[i + 1] + 1;
            if runs[i] >= 3 {
                closers.push((runs[i], i));
            }
        }
    }
    closers.sort_unstable();
    let mut inline = [0; 5];
    let mut cursor = 0;
    let mut i = 0;
    'scan: while i < len {
        let open = i;
        i += 1;
        let delimiter = units[open];
        let (slot, width) = match delimiter {
            96 => (0, 1),
            42 => (1, 2),
            95 => (2, 2),
            126 => (3, 2),
            124 => (4, 2),
            _ => continue,
        };
        let run = runs[open];
        if run >= 3 && (open == cursor || units[open - 1] != 96) {
            for n in [run, 4, 3] {
                if n > run {
                    continue;
                }
                let body = open + n;
                let index = closers.partition_point(|&x| x < (n, body + 1));
                if let Some(&(count, end)) = closers.get(index)
                    && count == n
                {
                    ranges.push(body..end);
                    cursor = end + n + usize::from(trailing(&units, end + n));
                    i = cursor;
                    continue 'scan;
                }
            }
        }
        if open != cursor && !space(units[open - 1]) {
            continue;
        }
        let body = open + width;
        if body >= len || units[body - 1] != delimiter || units[body] == 10 {
            continue;
        }
        let mut end = inline[slot];
        if end <= body {
            end = body + 1;
            while end < len && units[end] != 10 {
                if units[end] == delimiter
                    && units.get(end + width - 1) == Some(&delimiter)
                    && (end + width == len || trailing(&units, end + width))
                {
                    break;
                }
                end += 1;
            }
            inline[slot] = end;
        }
        if end < len && units[end] != 10 {
            if slot == 0 {
                ranges.push(body..end);
            }
            cursor = end + width + usize::from(trailing(&units, end + width));
            i = cursor;
        }
    }
}
