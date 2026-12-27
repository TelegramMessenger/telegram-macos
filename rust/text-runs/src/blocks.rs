use std::ops::Range;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Kind {
    Other,
    Quote,
    Pre(u32),
}

#[derive(Debug)]
pub struct Entity {
    pub range: Range<i64>,
    pub kind: Kind,
}

#[derive(Debug, PartialEq)]
pub struct Mark {
    pub range: Range<i64>,
    pub source: Option<usize>,
}

#[derive(Debug, PartialEq)]
pub struct Paragraphs {
    pub text: String,
    pub marks: Vec<Mark>,
    pub colors: Vec<Mark>,
}

fn clip(range: &Range<i64>, length: i64) -> Range<i64> {
    let start = range.start.clamp(0, length);
    start..range.end.clamp(start, length)
}

fn separate(entities: &[Entity], length: i64) -> Vec<Mark> {
    let mut marks = Vec::with_capacity(entities.len());
    let mut blocks = Vec::new();
    for (i, entity) in entities.iter().enumerate() {
        let mut range = entity.range.clone();
        if entity.kind != Kind::Other {
            range = clip(&range, length);
            if !range.is_empty() {
                blocks.push(i);
            }
        }
        marks.push(Mark { range, source: Some(i) });
    }
    blocks.sort_unstable_by_key(|&i| (marks[i].range.start, std::cmp::Reverse(i)));
    if blocks.windows(2).all(|p| marks[p[0]].range.end <= marks[p[1]].range.start) {
        return marks;
    }
    let mut covered = 0;
    let mut visible = Vec::new();
    for i in blocks {
        let r = &mut marks[i].range;
        let start = r.start.max(covered);
        if start < r.end {
            visible.push(Mark { range: start..r.end, source: Some(i) });
            covered = r.end;
        }
        r.end = start.min(r.end);
    }
    let mut result = Vec::new();
    for (i, e) in entities.iter().enumerate() {
        if e.kind == Kind::Other {
            result.push(Mark { range: e.range.clone(), source: Some(i) });
        }
    }
    for (i, mark) in marks.into_iter().enumerate() {
        if matches!(entities[i].kind, Kind::Pre(_)) && !mark.range.is_empty() {
            result.push(Mark { range: mark.range, source: None });
        }
    }
    result.extend(visible);
    result
}

fn newline(unit: u16) -> bool {
    matches!(unit, 10..=13 | 0x85 | 0x2028 | 0x2029)
}

pub fn paragraphs(text: &str, entities: &[Entity], syntax: &[Range<i64>], separate_lines: bool) -> Paragraphs {
    let units: Vec<_> = text.encode_utf16().collect();
    let length = units.len() as i64;
    let marks = separate(entities, length);
    let colors = syntax.iter().enumerate().map(|(i, r)| Mark { range: r.clone(), source: Some(i) }).collect();
    let mut result = Paragraphs { text: String::new(), marks, colors };
    let mut blocks = Vec::new();
    if separate_lines {
        for mark in &result.marks {
            if let Some(i) = mark.source
                && entities[i].kind != Kind::Other
                && !mark.range.is_empty()
            {
                blocks.push((mark.range.start as usize..mark.range.end as usize, entities[i].kind));
            }
        }
    }
    if blocks.is_empty() {
        result.text = text.to_owned();
        return result;
    }
    blocks.sort_unstable_by_key(|(r, _)| r.start);
    let mut output = Vec::with_capacity(units.len());
    let mut positions = vec![None; units.len()];
    let mut after_block = false;
    let mut append = |range: Range<usize>, block: bool| {
        if range.is_empty() {
            return;
        }
        if (block || after_block) && output.last().is_some_and(|&u| !newline(u)) && !newline(units[range.start]) {
            output.push(10);
        }
        for i in range {
            positions[i] = Some(output.len() as i64);
            output.push(units[i]);
        }
        after_block = block;
    };
    let mut cursor = 0;
    let mut blocks = blocks.into_iter().peekable();
    while let Some((mut range, kind)) = blocks.next() {
        if matches!(kind, Kind::Pre(_)) {
            while let Some((next, _)) = blocks.next_if(|(r, k)| *k == kind && r.start == range.end) {
                range.end = next.end;
            }
        }
        append(cursor..range.start, false);
        cursor = range.end;
        while !range.is_empty() && newline(units[range.start]) {
            range.start += 1;
        }
        while !range.is_empty() && newline(units[range.end - 1]) {
            range.end -= 1;
        }
        append(range, true);
    }
    append(cursor..units.len(), false);
    if units.len() == output.len() && positions.iter().all(Option::is_some) {
        result.text = text.to_owned();
        return result;
    }
    result.text = String::from_utf16_lossy(&output);
    let mut next = output.len() as i64;
    let mut ends = vec![0; units.len() + 1];
    let mut starts = vec![next; units.len() + 1];
    for i in (0..units.len()).rev() {
        next = positions[i].unwrap_or(next);
        starts[i] = next;
    }
    for (i, p) in positions.into_iter().enumerate() {
        ends[i + 1] = p.map_or(ends[i], |v| v + 1);
    }
    let map = |mark: &mut Mark| {
        let r = clip(&mark.range, length);
        mark.range = starts[r.start as usize]..ends[r.end as usize];
        !mark.range.is_empty()
    };
    result.marks.retain_mut(map);
    result.colors.retain_mut(map);
    result
}
