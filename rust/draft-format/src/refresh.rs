mod unicode17;

use super::line_break;
use std::ops::Range;

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Span {
    pub range: Range<usize>,
    pub identity: usize,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Refreshed {
    pub quotes: Vec<Span>,
    pub mentions: Vec<Span>,
}

pub fn refresh(text: &[u16], quotes: &[Span], mentions: &[Span], peers: &[i64]) -> Option<Refreshed> {
    let invalid = |s: &Span| s.range.start > s.range.end || s.range.end > text.len();
    if quotes.iter().any(invalid)
        || !quotes.is_sorted_by_key(|s| s.range.start)
        || mentions.iter().any(|s| invalid(s) || s.identity >= peers.len())
        || mentions.windows(2).any(|pair| pair[0].range.end > pair[1].range.start)
    {
        return None;
    }
    Some(Refreshed { quotes: expand_quotes(text, quotes), mentions: adjust_mentions(text, mentions, peers) })
}

fn expand_quotes(text: &[u16], quotes: &[Span]) -> Vec<Span> {
    let mut result: Vec<Span> = Vec::new();
    let mut scanned = 0;
    for group in quotes.chunk_by(|a, b| a.identity == b.identity) {
        let first = group[0].range.start;
        let mut start = first.max(scanned);
        let mut end = group[group.len() - 1].range.end;
        if start >= end {
            continue;
        }
        scanned = end;
        while start < end && line_break(text, start) {
            start += 1;
        }
        if start == end {
            continue;
        }
        while line_break(text, end - 1) {
            end -= 1;
        }
        end = line_end(text, end);
        scanned = scanned.max(end);
        if let Some(last) = result.last_mut()
            && first < last.range.end
        {
            last.range.end = end;
        } else {
            while start > 0 && !line_break(text, start - 1) {
                start -= 1;
            }
            result.push(Span { range: start..end, identity: group[0].identity });
        }
    }
    result
}

fn line_end(text: &[u16], mut end: usize) -> usize {
    while end < text.len() && !line_break(text, end) {
        end += 1;
    }
    end
}

fn alphanumeric(unit: u16) -> bool {
    if unit < 128 {
        return (unit as u8).is_ascii_alphanumeric();
    }
    unicode17::ALPHANUMERIC.partition_point(|&start| start <= unit) % 2 == 1
}

fn name(unit: u16) -> bool {
    unit == 32 || alphanumeric(unit)
}

fn adjust_mentions(text: &[u16], mentions: &[Span], peers: &[i64]) -> Vec<Span> {
    let mut result = Vec::with_capacity(mentions.len());
    for group in mentions.chunk_by(|a, b| a.range.end == b.range.start && peers[a.identity] == peers[b.identity]) {
        result
            .push(Span { range: group[0].range.start..group[group.len() - 1].range.end, identity: group[0].identity });
    }
    let mut lower = 0;
    for i in 0..result.len() {
        let upper = result.get(i + 1).map_or(text.len(), |next| next.range.start);
        let range = &mut result[i].range;
        let edge = |&unit: &u16| name(unit) || (0xd800..=0xdfff).contains(&unit);
        if let Some(first) = text[range.clone()].iter().position(edge)
            && name(text[range.start + first])
        {
            range.start += first;
        }
        if let Some(last) = text[range.clone()].iter().rposition(edge)
            && name(text[range.start + last])
        {
            range.end = range.start + last + 1;
        }
        while range.start > lower && alphanumeric(text[range.start - 1]) {
            range.start -= 1;
        }
        while range.end < upper && alphanumeric(text[range.end]) {
            range.end += 1;
        }
        lower = range.end;
    }
    result.retain(|s| !s.range.is_empty());
    if result.len() > 1 {
        result.dedup_by(|next, prev| {
            if next.identity != prev.identity || !text[prev.range.end..next.range.start].iter().copied().all(name) {
                return false;
            }
            prev.range.end = next.range.end;
            true
        });
        let mut seen = vec![false; peers.len()];
        result.retain(|s| !std::mem::replace(&mut seen[s.identity], true));
    }
    result
}
