use super::{Draft, Edits, Kind, Mark, marks};
use marks::{LIMIT, scan, space};
use std::collections::HashMap;
use std::ops::Range;
use telegram_characters::{cluster_end, joins_the_last};

#[derive(Default)]
pub struct Shortcuts {
    table: HashMap<Vec<u16>, Vec<u16>>,
    starts: [u64; 2],
    wide: bool,
}

impl<'a> FromIterator<(&'a str, &'a str)> for Shortcuts {
    fn from_iter<T: IntoIterator<Item = (&'a str, &'a str)>>(pairs: T) -> Self {
        let mut result = Self::default();
        for (alias, emoji) in pairs {
            match alias.as_bytes().first() {
                Some(&first) if first.is_ascii() => result.starts[first as usize / 64] |= 1 << (first % 64),
                first => result.wide |= first.is_some(),
            }
            if !emoji.is_empty() {
                result.table.insert(alias.encode_utf16().collect(), emoji.encode_utf16().collect());
            }
        }
        result
    }
}

impl Shortcuts {
    fn starts_with(&self, byte: u8) -> bool {
        byte.is_ascii() && self.starts[byte as usize / 64] & (1 << (byte % 64)) != 0
    }

    fn may_expand(&self, text: &str) -> bool {
        let mut units = Vec::new();
        self.wide
            || text.bytes().enumerate().any(|(at, byte)| {
                if !self.starts_with(byte) || !text[..at].chars().next_back().is_none_or(separator) {
                    return false;
                }
                let token = text[at..].split(separator).next().unwrap_or_default();
                if token.len() < 2 {
                    return false;
                }
                units.clear();
                units.extend(token.encode_utf16());
                self.table.contains_key(&units)
            })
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

pub fn literal_ranges(text: &str, marks: &[Mark]) -> Vec<Range<usize>> {
    let source: Vec<_> = text.encode_utf16().collect();
    let mut protected: Vec<_> = marks
        .iter()
        .filter(|m| matches!(m.kind, Kind::Pre | Kind::Code | Kind::Mention | Kind::Url) && m.start < m.end && m.start >= 0)
        .map(|m| m.start as usize..m.end as usize)
        .collect();
    if source.len() <= 16384 && source.contains(&96) {
        literals(&source, &mut protected);
    }
    protected
}

impl Shortcuts {
    pub fn find(&self, text: &str, skipping: &[Range<usize>]) -> Vec<(Range<usize>, String)> {
        let source: Vec<_> = text.encode_utf16().collect();
        let mut matches = Vec::new();
        let mut start = 0;
        for token in source.split(|&u| space(u) || u == 0x200b) {
            let end = start + token.len();
            if token.len() >= 2 {
                let first = token[0] as usize;
                if (first >= 128 || self.starts[first / 64] & (1 << (first % 64)) != 0)
                    && let Some(emoji) = self.table.get(token)
                    && !skipping.iter().any(|r| r.start < end && start < r.end)
                {
                    matches.push((start..end, String::from_utf16_lossy(emoji)));
                }
            }
            start = end + 1;
        }
        matches
    }
}

pub fn expand_shortcuts(text: &str, marks: &[Mark], selection: Range<usize>, shortcuts: &Shortcuts) -> Draft {
    let text = if marks.is_empty() { trimmed(text) } else { text };
    if !(marks.is_empty() && text.contains('\u{2028}')) && !shortcuts.may_expand(text) {
        let length = text.bytes().map(|b| usize::from(b & 0xc0 != 0x80) + usize::from(b >= 0xf0)).sum();
        return unchanged(text.to_owned(), marks, selection, length);
    }
    let mut source: Vec<_> = text.encode_utf16().collect();
    if marks.is_empty() {
        replace_lines(&mut source);
    }
    let mut protected: Vec<_> = marks
        .iter()
        .filter(|m| {
            matches!(m.kind, Kind::Pre | Kind::Code | Kind::Mention | Kind::Url) && m.start < m.end && m.start >= 0
        })
        .map(|m| m.start as usize..m.end as usize)
        .collect();
    if source.len() <= LIMIT && source.contains(&96) {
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
            if (first >= 128 && shortcuts.wide || first < 128 && shortcuts.starts_with(first as u8))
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
    if edits.changes.is_empty() {
        return unchanged(String::from_utf16_lossy(&source), marks, selection, source.len());
    }
    edits.finish(&source, marks::normalize(marks, source.len(), marks::Priority::Start, |a, b| a == b), false)
}

fn unchanged(text: String, marks: &[Mark], selection: Range<usize>, length: usize) -> Draft {
    let mut marks = marks.to_vec();
    marks.sort_by_key(|m| (m.kind, m.start));
    Draft { text, selection: if marks.is_empty() { length..length } else { selection }, marks }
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

fn markdown_units(source: &[u16]) -> Vec<u16> {
    let mut units = Vec::with_capacity(source.len() + 6);
    units.extend(source.iter().map(|&u| if u == 0xfffc { 10 } else { u }));
    replace_lines(&mut units);
    units
}

fn last_line(units: &[u16]) -> &[u16] {
    if units.windows(3).any(|run| run == [96; 3]) {
        return units;
    }
    &units[units.iter().rposition(|&u| u == 10 || u == 0xfffc).map_or(0, |at| at + 1)..]
}

pub fn typing_in_code(prefix: &[u16], list_start: Option<usize>) -> Option<bool> {
    if let Some(start) = list_start {
        let marker = last_line(prefix.get(..=start)?);
        if marker.contains(&96) && marks::ends_in_code(markdown_units(marker)) {
            return Some(true);
        }
    }
    let prefix = last_line(prefix);
    if !prefix.contains(&96) {
        return Some(false);
    }
    let mut units = markdown_units(prefix);
    if list_start.is_some() {
        units.extend([10, 0x2022]);
    }
    Some(marks::ends_in_code(units))
}

fn literals(source: &[u16], ranges: &mut Vec<Range<usize>>) {
    for found in scan(&markdown_units(source)) {
        if matches!(found.kind, Kind::Pre | Kind::Code) {
            ranges.push(found.body);
        }
    }
}
