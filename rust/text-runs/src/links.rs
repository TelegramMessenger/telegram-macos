use std::ops::Range;

#[derive(Clone, Copy, Eq, PartialEq)]
pub enum Kind {
    Plain,
    Styled,
    Emoji,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Run {
    pub range: Range<i32>,
    pub source: Option<usize>,
    pub recolor: bool,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Link {
    pub range: Range<i32>,
    pub source: usize,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Overlay {
    pub runs: Vec<Run>,
    pub links: Vec<Link>,
}

pub fn overlay(
    length: i32,
    runs: &[(Range<i32>, Kind)],
    links: &[Range<i32>],
    detected: &[Range<i32>],
) -> Option<Overlay> {
    let mut added = Vec::new();
    let mut points = Vec::new();
    for (i, range) in detected.iter().enumerate() {
        if range.start >= 0 && !range.is_empty() && range.end <= length {
            added.push(Link { range: range.clone(), source: links.len() + i });
            points.extend([range.start, range.end]);
        }
    }
    if added.is_empty() {
        return Some(Overlay {
            runs: runs
                .iter()
                .enumerate()
                .map(|(i, (r, _))| Run { range: r.clone(), source: Some(i), recolor: false })
                .collect(),
            links: links.iter().enumerate().map(|(i, r)| Link { range: r.clone(), source: i }).collect(),
        });
    }
    points.sort_unstable();
    for (range, kind) in runs {
        if *kind == Kind::Emoji
            && points.get(points.partition_point(|&p| p <= range.start)).is_some_and(|&p| p < range.end)
        {
            return None;
        }
    }
    added.sort_by_key(|link| link.range.start);
    let mut covered: Vec<Range<i32>> = Vec::new();
    for link in &added {
        if let Some(last) = covered.last_mut()
            && link.range.start <= last.end
        {
            last.end = last.end.max(link.range.end);
        } else {
            covered.push(link.range.clone());
        }
    }
    points.extend([0, length]);
    for (range, _) in runs {
        points.extend([range.start, range.end]);
    }
    points.sort_unstable();
    points.dedup();
    let mut kept = subtract(links, &covered);
    kept.extend(added);
    kept.sort_by_key(|link| link.range.start);
    Some(Overlay { runs: paint(runs, &points, &covered), links: kept })
}

fn paint(runs: &[(Range<i32>, Kind)], points: &[i32], covered: &[Range<i32>]) -> Vec<Run> {
    let mut order: Vec<_> = (0..runs.len()).collect();
    order.sort_by_key(|&i| runs[i].0.start);
    let mut order = order.into_iter().peekable();
    let mut active: Vec<usize> = Vec::new();
    let mut painted = Vec::with_capacity(points.len() - 1);
    let mut colors = covered.iter().peekable();
    for pair in points.windows(2) {
        let (start, end) = (pair[0], pair[1]);
        while active.last().is_some_and(|&i| runs[i].0.end <= start) {
            active.pop();
        }
        while let Some(i) = order.next_if(|&i| runs[i].0.start == start) {
            if !runs[i].0.is_empty() {
                active.push(i);
            }
        }
        while colors.next_if(|r| r.end <= start).is_some() {}
        let recolor = colors.peek().is_some_and(|r| r.start <= start);
        let source = active.last().copied();
        if recolor || source.is_some_and(|i| runs[i].1 != Kind::Plain) {
            painted.push(Run { range: start..end, source, recolor });
        }
    }
    painted
}

fn subtract(links: &[Range<i32>], covered: &[Range<i32>]) -> Vec<Link> {
    let mut kept = Vec::new();
    for (source, range) in links.iter().enumerate() {
        if range.is_empty() {
            kept.push(Link { range: range.clone(), source });
            continue;
        }
        let mut start = range.start;
        let first = covered.partition_point(|r| r.end <= start);
        for r in &covered[first..] {
            if r.start >= range.end {
                break;
            }
            if start < r.start {
                kept.push(Link { range: start..r.start, source });
            }
            start = r.end;
        }
        if start < range.end {
            kept.push(Link { range: start..range.end, source });
        }
    }
    kept
}
