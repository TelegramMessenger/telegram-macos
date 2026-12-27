use std::collections::BinaryHeap;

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
    pub(crate) fn literal(self) -> bool {
        matches!(self.kind, Kind::Pre | Kind::Code | Kind::Mention | Kind::Url)
    }
}

pub(crate) fn append(out: &mut Vec<Mark>, m: Mark) {
    if let Some(last) = out.last_mut()
        && last.kind == m.kind
        && last.end == m.start
        && match m.kind {
            Kind::Quote | Kind::Animated => false,
            Kind::Pre | Kind::Mention | Kind::Url | Kind::Date => last.payload == m.payload,
            _ => true,
        }
    {
        last.end = m.end;
    } else {
        out.push(m);
    }
}

pub(crate) fn normalize(mut marks: Vec<Mark>, len: usize) -> Vec<Mark> {
    marks.retain_mut(|m| {
        m.start = m.start.max(0);
        m.end = m.end.min(len as isize);
        m.start < m.end
    });
    let mut order: Vec<_> = (0..marks.len()).collect();
    order.sort_by_key(|&i| (marks[i].kind, marks[i].start));
    let mut out: Vec<Mark> = Vec::with_capacity(marks.len());
    let mut active = BinaryHeap::new();
    let mut previous = None;
    for group in order.chunk_by(|&a, &b| marks[a].kind == marks[b].kind) {
        let mut next = 0;
        let mut pos = marks[group[0]].start;
        while next < group.len() || !active.is_empty() {
            if active.is_empty() {
                pos = marks[group[next]].start;
            }
            while next < group.len() && marks[group[next]].start <= pos {
                active.push(group[next]);
                next += 1;
            }
            let Some(&index) = active.peek() else { break };
            let mut m = marks[index];
            if m.end <= pos {
                active.pop();
                continue;
            }
            m.start = pos;
            if let Some(&i) = group.get(next) {
                m.end = m.end.min(marks[i].start);
            }
            pos = m.end;
            if previous == Some(index)
                && let Some(last) = out.last_mut()
            {
                last.end = m.end;
            } else {
                append(&mut out, m);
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
