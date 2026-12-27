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

fn replace(text: &str, entities: &[Entity<'_>], syntax: &[Range<i64>], emoji: bool) -> Message {
    let mut order = Vec::new();
    let mut marks = Vec::with_capacity(entities.len());
    for (i, entity) in entities.iter().enumerate() {
        match entity.kind {
            Kind::Emoji if emoji => {
                order.push((i, "🤡"));
                continue;
            }
            Kind::Date(s) if !emoji => order.push((i, s)),
            _ => {}
        }
        marks.push(Mark { source: i, range: entity.range.clone() });
    }
    let mut result = Message { text: String::new(), entities: marks, syntax: Vec::new(), emoji: Vec::new() };
    order.sort_by_key(|&(i, _)| {
        let start = entities[i].range.start;
        if emoji { start.max(0) } else { start }
    });
    let units: Vec<_> = text.encode_utf16().collect();
    let len = units.len() as i64;
    let mut raw_end = i64::MIN;
    let mut cursor = 0;
    let mut out = 0;
    let mut changes = Vec::with_capacity(order.len());
    let mut dates = vec![false; if emoji { 0 } else { entities.len() }];
    let append = |s: &mut String, range: Range<i64>| {
        s.extend(
            char::decode_utf16(units[range.start as usize..range.end as usize].iter().copied())
                .map(|c| c.unwrap_or(char::REPLACEMENT_CHARACTER)),
        );
    };
    for (source, value) in order {
        let r = &entities[source].range;
        let start = r.start.clamp(0, len);
        let end = r.end.clamp(start, len);
        if (emoji && (start == end || start < cursor)) || (!emoji && r.start < raw_end) {
            continue;
        }
        raw_end = r.end;
        append(&mut result.text, cursor..start);
        result.text.push_str(value);
        out += start - cursor;
        let range = out..out + value.encode_utf16().count() as i64;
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
        result.text = text.to_owned();
        result.syntax = syntax.iter().enumerate().map(|(source, r)| Mark { source, range: r.clone() }).collect();
        return result;
    }
    append(&mut result.text, cursor..len);
    let offset = |pos: i64, upper: bool| {
        let pos = if emoji { pos.clamp(0, len) } else { pos };
        let i =
            changes.partition_point(|c| c.input.end < pos || (c.input.end == pos && (!upper || !c.input.is_empty())));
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
    };
    let mapped = |r: &Range<i64>| {
        let start = offset(r.start, false);
        start..offset(r.end, true).max(start)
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
