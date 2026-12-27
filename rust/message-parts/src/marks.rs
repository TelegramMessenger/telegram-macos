use std::borrow::Cow;
use std::ops::Range;

#[derive(Clone, Debug, Eq, PartialEq)]
pub enum Kind<'a> {
    Bold,
    Italic,
    Pre(Cow<'a, str>),
    Code,
    Strike,
    User(usize),
    Url(usize),
    Spoiler,
    Underline,
    Animated(usize),
    Date(usize),
    Quote(usize),
    AnalyticsExcluded,
}

impl Kind<'_> {
    pub(super) fn weight(&self) -> u8 {
        match self {
            Self::Bold => 0,
            Self::Italic => 1,
            Self::Pre(_) => 2,
            Self::Code => 3,
            Self::Strike => 4,
            Self::User(_) => 5,
            Self::Url(_) => 6,
            Self::Spoiler => 7,
            Self::Underline => 8,
            Self::Animated(_) => 9,
            Self::Date(_) => 10,
            Self::Quote(_) => 11,
            Self::AnalyticsExcluded => 12,
        }
    }

    fn joins(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Quote(_) | Self::Animated(_), _) => false,
            (Self::Pre(a), Self::Pre(b)) => telegram_characters::is_same(a, b),
            _ => self == other,
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Mark<'a> {
    pub range: Range<isize>,
    pub kind: Kind<'a>,
}

impl Mark<'_> {
    pub(super) fn clip(&mut self, range: &Range<usize>) -> bool {
        let start = range.start as isize;
        self.range = self.range.start.max(start) - start
            ..self.range.end.min(range.end as isize).max(0) - start;
        !self.range.is_empty()
    }

    fn merge(&mut self, next: &Self) -> bool {
        if self.range.end >= next.range.start
            && next.range.end >= self.range.start
            && self.kind.joins(&next.kind)
        {
            self.range.start = self.range.start.min(next.range.start);
            self.range.end = self.range.end.max(next.range.end);
            return true;
        }
        false
    }
}

fn append<'a>(out: &mut Vec<Mark<'a>>, mark: Mark<'a>) {
    if !mark.range.is_empty() && !out.last_mut().is_some_and(|last| last.merge(&mark)) {
        out.push(mark);
    }
}

pub(super) fn normalize<'a>(input: &[Mark<'a>], length: usize) -> Vec<Mark<'a>> {
    let mut sorted = input.to_vec();
    sorted.sort_by_key(|m| (m.kind.weight(), m.range.start));
    sorted.retain_mut(|m| m.clip(&(0..length)));

    let mut result = Vec::with_capacity(sorted.len());
    let mut active = Vec::<Mark>::new();
    for group in sorted.chunk_by(|a, b| a.kind.weight() == b.kind.weight()) {
        for next in group {
            while active
                .last()
                .is_some_and(|m| m.range.end <= next.range.start)
            {
                if let Some(done) = active.pop() {
                    append(&mut result, done);
                }
            }
            if let Some(previous) = active.last() {
                append(
                    &mut result,
                    Mark {
                        kind: previous.kind.clone(),
                        range: previous.range.start..next.range.start,
                    },
                );
                while active.last().is_some_and(|m| m.range.end <= next.range.end) {
                    active.pop();
                }
                if let Some(tail) = active.last_mut() {
                    tail.range.start = next.range.end;
                }
            }
            active.push(next.clone());
        }
        for mark in active.drain(..).rev() {
            append(&mut result, mark);
        }
    }
    let mut blocks = result
        .iter()
        .filter(|m| matches!(m.kind, Kind::Pre(_)))
        .peekable();
    if blocks.peek().is_none() {
        return result;
    }
    let mut out = Vec::with_capacity(result.len());
    for mark in &result {
        if mark.kind != Kind::Code {
            out.push(mark.clone());
            continue;
        }
        let mut start = mark.range.start;
        while let Some(block) = blocks.peek() {
            if block.range.start >= mark.range.end {
                break;
            }
            if start < block.range.start {
                out.push(Mark {
                    range: start..block.range.start,
                    kind: Kind::Code,
                });
            }
            start = start.max(block.range.end);
            if start >= mark.range.end {
                break;
            }
            blocks.next();
        }
        if start < mark.range.end {
            out.push(Mark {
                range: start..mark.range.end,
                kind: Kind::Code,
            });
        }
    }
    out
}

pub(super) fn finish(marks: &mut Vec<Mark>) {
    marks.sort_by_key(|m| m.kind.weight());
    marks.dedup_by(|next, previous| previous.merge(next));
    marks.sort_by_key(|m| (m.kind.weight(), m.range.start));
}
