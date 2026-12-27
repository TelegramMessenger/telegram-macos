#![forbid(unsafe_code)]

mod markdown;

pub use markdown::{LIMIT, Match, ends_in_code, scan, space};
use std::collections::BinaryHeap;
use std::ops::Range;

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub enum Kind {
    Bold,
    Italic,
    Pre,
    Code,
    Strike,
    Mention,
    Url,
    Spoiler,
    Underline,
    Animated,
    Date,
    Quote,
    AnalyticsExcluded,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Mark {
    pub kind: Kind,
    pub start: isize,
    pub end: isize,
    pub payload: usize,
}

impl Mark {
    pub fn clip(&mut self, range: &Range<usize>) -> bool {
        let start = range.start as isize;
        self.start = self.start.max(start) - start;
        self.end = self.end.min(range.end as isize).max(0) - start;
        self.start < self.end
    }

    pub fn merge(&mut self, next: &Self, same_language: impl Fn(usize, usize) -> bool) -> bool {
        if self.kind == next.kind
            && self.end >= next.start
            && next.end >= self.start
            && match self.kind {
                Kind::Quote | Kind::Animated => false,
                Kind::Pre => same_language(self.payload, next.payload),
                Kind::Mention | Kind::Url | Kind::Date => self.payload == next.payload,
                _ => true,
            }
        {
            self.start = self.start.min(next.start);
            self.end = self.end.max(next.end);
            return true;
        }
        false
    }
}

pub fn append(out: &mut Vec<Mark>, mark: Mark, same_language: impl Fn(usize, usize) -> bool) {
    if !out.last_mut().is_some_and(|last| last.merge(&mark, same_language)) {
        out.push(mark);
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Priority {
    Input,
    Start,
}

pub fn normalize(
    marks: &[Mark],
    len: usize,
    priority: Priority,
    same_language: impl Fn(usize, usize) -> bool,
) -> Vec<Mark> {
    let mut order = Vec::with_capacity(marks.len());
    order.extend((0..marks.len()).filter(|&i| marks[i].start.max(0) < marks[i].end.min(len as isize)));
    order.sort_by_key(|&i| (marks[i].kind, marks[i].start));
    let mut out: Vec<Mark> = Vec::with_capacity(order.len());
    let mut active = Vec::new();
    let mut pending = BinaryHeap::new();
    let mut previous = None;
    for group in order.chunk_by(|&a, &b| marks[a].kind == marks[b].kind) {
        if group.windows(2).all(|pair| marks[pair[0]].end <= marks[pair[1]].start) {
            for &i in group {
                let mut m = marks[i];
                m.clip(&(0..len));
                append(&mut out, m, &same_language);
            }
            continue;
        }
        let mut next = 0;
        let mut pos = 0;
        while next < group.len() || !active.is_empty() || !pending.is_empty() {
            if active.is_empty() && pending.is_empty() {
                pos = marks[group[next]].start.max(0);
            }
            while next < group.len() && marks[group[next]].start <= pos {
                let i = group[next];
                if priority == Priority::Start || active.last().is_none_or(|&last| last < i) {
                    active.push(i);
                } else if active.last().is_some_and(|&last| marks[last].end < marks[i].end) {
                    pending.push(i);
                }
                next += 1;
            }
            let Some(&index) = active.last().max(pending.peek()) else { break };
            let mut m = marks[index];
            if m.end.min(len as isize) <= pos {
                if active.last() == Some(&index) {
                    active.pop();
                } else {
                    pending.pop();
                }
                continue;
            }
            m.start = pos;
            m.end = m.end.min(group.get(next).map_or(len as isize, |&i| marks[i].start));
            pos = m.end;
            if let Some(last) = out.last_mut()
                && previous == Some(index)
            {
                last.end = m.end;
            } else {
                append(&mut out, m, &same_language);
            }
            previous = Some(index);
        }
    }
    let first = out.partition_point(|m| m.kind < Kind::Pre);
    let code = out.partition_point(|m| m.kind < Kind::Code);
    let after = out.partition_point(|m| m.kind <= Kind::Code);
    if first < code && code < after {
        let mut pieces = Vec::new();
        let mut blocks = out[first..code].iter().peekable();
        for mut m in out[code..after].iter().copied() {
            while let Some(&block) = blocks.peek() {
                if block.start >= m.end {
                    break;
                }
                if m.start < block.start {
                    pieces.push(Mark { end: block.start, ..m });
                }
                m.start = m.start.max(block.end);
                if m.start >= m.end {
                    break;
                }
                blocks.next();
            }
            if m.start < m.end {
                pieces.push(m);
            }
        }
        out.splice(code..after, pieces);
    }
    out
}
