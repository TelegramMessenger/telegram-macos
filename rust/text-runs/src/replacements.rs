use std::ops::Range;

#[derive(Clone, Copy, Debug)]
pub enum Kind<'a> {
    Other,
    Date(&'a str),
    Emoji,
}

#[derive(Debug)]
pub struct Entity<'a> {
    pub range: Range<i64>,
    pub kind: Kind<'a>,
}

#[derive(Debug, PartialEq)]
pub struct Mark {
    pub source: usize,
    pub range: Range<i64>,
}

#[derive(Debug, PartialEq)]
pub struct Message {
    pub text: String,
    pub entities: Vec<Mark>,
    pub syntax: Vec<Mark>,
    pub emoji: Vec<Mark>,
}

struct Change {
    input: Range<i64>,
    output: Range<i64>,
}

pub fn dates(text: &str, entities: &[Entity<'_>]) -> Message {
    replace(text, entities, &[], false)
}

pub fn embed(text: &str, entities: &[Entity<'_>], syntax: &[Range<i64>]) -> Message {
    replace(text, entities, syntax, true)
}

pub(crate) fn utf16_len(text: &str) -> i64 {
    if text.is_ascii() {
        return text.len() as i64;
    }
    text.bytes().map(|b| i64::from(b & 0xc0 != 0x80) + i64::from(b >= 0xf0)).sum()
}

struct Utf16Cursor<'a> {
    chars: std::str::CharIndices<'a>,
    ascii: bool,
    units: i64,
    scalar_start: usize,
}

impl Utf16Cursor<'_> {
    fn boundary(&mut self, at: i64) -> Range<usize> {
        if self.ascii {
            return at as usize..at as usize;
        }
        while self.units < at {
            let Some((index, ch)) = self.chars.next() else {
                break;
            };
            self.scalar_start = index;
            self.units += ch.len_utf16() as i64;
        }
        let end = self.chars.offset();
        let start = if self.units > at { self.scalar_start } else { end };
        start..end
    }
}

fn replace(text: &str, entities: &[Entity<'_>], syntax: &[Range<i64>], emoji: bool) -> Message {
    const EMOJI: &str = "🤡";
    let mut order = Vec::new();
    let mut marks = Vec::with_capacity(entities.len());
    for (i, entity) in entities.iter().enumerate() {
        match entity.kind {
            Kind::Emoji if emoji => {
                order.push((i, EMOJI));
                continue;
            }
            Kind::Date(s) if !emoji => order.push((i, s)),
            _ => {}
        }
        marks.push(Mark { source: i, range: entity.range.clone() });
    }
    let unchanged = |marks| Message {
        text: text.to_owned(),
        entities: marks,
        syntax: syntax.iter().enumerate().map(|(source, r)| Mark { source, range: r.clone() }).collect(),
        emoji: Vec::new(),
    };
    if order.is_empty() {
        return unchanged(marks);
    }
    let len = utf16_len(text);
    let mut result = Message {
        text: String::with_capacity(text.len() + 3 * order.len().min(text.len())),
        entities: marks,
        syntax: Vec::new(),
        emoji: Vec::new(),
    };
    order.sort_by_key(|&(i, _)| {
        let start = entities[i].range.start;
        if emoji { start.max(0) } else { start }
    });
    let mut raw_end = i64::MIN;
    let mut cursor = 0;
    let mut out = 0;
    let mut changes = Vec::with_capacity(order.len());
    let mut dates = vec![false; if emoji { 0 } else { entities.len() }];
    let mut input =
        Utf16Cursor { chars: text.char_indices(), ascii: len == text.len() as i64, units: 0, scalar_start: 0 };
    let mut from = 0..0;
    for (source, value) in order {
        let r = &entities[source].range;
        let start = r.start.clamp(0, len);
        let end = r.end.clamp(start, len);
        if (emoji && (start == end || start < cursor)) || (!emoji && r.start < raw_end) {
            continue;
        }
        raw_end = r.end;
        if cursor < start {
            if !from.is_empty() {
                result.text.push(char::REPLACEMENT_CHARACTER);
            }
            let to = input.boundary(start);
            result.text.push_str(&text[from.end..to.start]);
            if !to.is_empty() {
                result.text.push(char::REPLACEMENT_CHARACTER);
            }
        }
        from = input.boundary(end);
        result.text.push_str(value);
        out += start - cursor;
        let width = if emoji { utf16_len(EMOJI) } else { utf16_len(value) };
        let range = out..out + width;
        out = range.end;
        cursor = end;
        changes.push(Change { input: start..end, output: range.clone() });
        if emoji {
            result.emoji.push(Mark { source, range });
        } else {
            dates[source] = true;
            result.entities[source].range = range;
        }
    }
    if changes.is_empty() {
        return unchanged(result.entities);
    }
    if !from.is_empty() {
        result.text.push(char::REPLACEMENT_CHARACTER);
    }
    result.text.push_str(&text[from.end..]);
    if result.text.len() < result.text.capacity() / 2 {
        result.text.shrink_to_fit();
    }
    let mapped = |r: &Range<i64>| {
        let start = offset(&changes, len, emoji, r.start, false);
        start..offset(&changes, len, emoji, r.end, true).max(start)
    };
    for mark in &mut result.entities {
        if emoji || !dates[mark.source] {
            mark.range = mapped(&mark.range);
        }
    }
    for (source, r) in syntax.iter().enumerate() {
        let range = mapped(r);
        if !range.is_empty() {
            result.syntax.push(Mark { source, range });
        }
    }
    result
}

fn offset(changes: &[Change], len: i64, emoji: bool, pos: i64, upper: bool) -> i64 {
    let Some(last) = changes.last() else {
        return pos;
    };
    let pos = if emoji { pos.clamp(0, len) } else { pos };
    if pos > last.input.end || (emoji && pos == last.input.end) {
        return pos.saturating_add(last.output.end - last.input.end);
    }
    let i = changes.partition_point(|c| c.input.end < pos || (c.input.end == pos && (!upper || !c.input.is_empty())));
    if let Some(c) = changes.get(i)
        && pos > c.input.start
    {
        return if emoji || upper { c.output.end } else { c.output.start };
    }
    if i == 0 {
        return pos;
    }
    let last = &changes[i - 1];
    pos.saturating_add(last.output.end - last.input.end)
}

pub fn emoji_range_wire(length: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(len) = i64::try_from(length) else {
        return false;
    };
    if len > i64::MAX / 2 {
        return false;
    }
    let Some((header, pairs)) = input.split_first_chunk::<8>() else {
        return false;
    };
    let Ok(placed) = usize::try_from(u64::from_le_bytes(*header)) else {
        return false;
    };
    let (pairs, []) = pairs.as_chunks::<16>() else {
        return false;
    };
    if placed == 0 || placed > pairs.len() {
        return false;
    }
    let Some(needed) = pairs
        .len()
        .checked_mul(16)
        .and_then(|n| placed.checked_mul(8).and_then(|m| n.checked_add(m)))
        .and_then(|n| n.checked_add(8))
    else {
        return false;
    };
    if output.len() != needed {
        return false;
    }
    let read = |record: &[u8; 16]| {
        let (words, []) = record.as_chunks::<8>() else { unreachable!() };
        i64::from_le_bytes(words[0])..i64::from_le_bytes(words[1])
    };
    let mut order: Vec<_> = pairs[..placed]
        .iter()
        .enumerate()
        .filter_map(|(i, record)| {
            let r = read(record);
            let start = r.start.clamp(0, len);
            let end = r.end.clamp(start, len);
            (start < end).then_some((i, start..end))
        })
        .collect();
    order.sort_by_key(|(_, r)| r.start);
    let mut changes = Vec::with_capacity(order.len());
    let mut cursor = 0;
    let mut shift = 0i64;
    let (count, rest) = output.split_first_chunk_mut::<8>().unwrap();
    let (kept, mapped) = rest.split_at_mut(placed * 24);
    for (index, r) in order {
        if r.start < cursor {
            continue;
        }
        let Some(start) = r.start.checked_add(shift) else {
            return false;
        };
        let Some(end) = start.checked_add(2) else {
            return false;
        };
        let base = changes.len() * 24;
        kept[base..base + 8].copy_from_slice(&(index as u64).to_le_bytes());
        kept[base + 8..base + 16].copy_from_slice(&start.to_le_bytes());
        kept[base + 16..base + 24].copy_from_slice(&end.to_le_bytes());
        cursor = r.end;
        shift = end - cursor;
        changes.push(Change { input: r, output: start..end });
    }
    if changes.is_empty() {
        return false;
    }
    *count = (changes.len() as u64).to_le_bytes();
    for (input, output) in pairs[placed..].iter().zip(mapped.chunks_exact_mut(16)) {
        let r = read(input);
        let start = offset(&changes, len, true, r.start, false);
        let end = offset(&changes, len, true, r.end, true).max(start);
        output[..8].copy_from_slice(&start.to_le_bytes());
        output[8..].copy_from_slice(&end.to_le_bytes());
    }
    true
}
