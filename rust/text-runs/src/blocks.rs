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

pub fn separate(entities: &[Entity], length: i64) -> Vec<Mark> {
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

struct Piece {
    input: Range<usize>,
    output: usize,
}

#[derive(Clone, Copy)]
struct Boundary {
    lower: usize,
    upper: usize,
}

fn mapped(pieces: &[Piece], range: Range<usize>) -> Option<Range<usize>> {
    let pieces = &pieces[pieces.partition_point(|p| p.input.end <= range.start)..];
    let first = pieces.first()?;
    if first.input.start >= range.end {
        return None;
    }
    let last = if range.end <= first.input.end {
        first
    } else {
        pieces[..pieces.partition_point(|p| p.input.start < range.end)].last()?
    };
    let lower = first.output + range.start.saturating_sub(first.input.start);
    let upper = last.output + (range.end.min(last.input.end) - last.input.start);
    Some(lower..upper)
}

pub fn paragraphs(text: &str, entities: &[Entity], syntax: &[Range<i64>], separate_lines: bool) -> Paragraphs {
    let ascii = text.is_ascii();
    let units: Vec<_> = if ascii { Vec::new() } else { text.encode_utf16().collect() };
    let length = if ascii { text.len() } else { units.len() };
    let marks = separate(entities, length as i64);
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
    let changed = if blocks.is_empty() {
        None
    } else if ascii {
        place(text.as_bytes(), blocks, &mut result)
            .map(|bytes| String::from_utf8(bytes).expect("ASCII with line breaks"))
    } else {
        place(&units, blocks, &mut result).map(|output| String::from_utf16_lossy(&output))
    };
    result.text = changed.unwrap_or_else(|| text.to_owned());
    result
}

// The app has already separated overlapping block ownership, applied native
// attribute concatenation, and calculated syntax colors. Reuse the same Rust
// placement and range-remapping algorithm without recomputing those stages.
pub fn prepared_paragraphs(units: &[u16], blocks: &[Range<usize>], marks: Vec<Mark>, colors: Vec<Mark>) -> Option<(Vec<u16>, Vec<Mark>, Vec<Mark>)> {
    let mut result = Paragraphs { text: String::new(), marks, colors };
    let blocks = blocks.iter().cloned().map(|r| (r, Kind::Quote)).collect::<Vec<_>>();
    let output = place(units, blocks, &mut result)?;
    Some((output, result.marks, result.colors))
}

fn place<T: Copy + From<u8> + Into<u16>>(
    units: &[T],
    mut blocks: Vec<(Range<usize>, Kind)>,
    result: &mut Paragraphs,
) -> Option<Vec<T>> {
    let newline = |unit: T| matches!(unit.into(), 10..=13 | 0x85 | 0x2028 | 0x2029);
    let length = units.len();
    blocks.sort_unstable_by_key(|(r, _)| r.start);
    const UNITS_PER_MARK: usize = 12;
    let dense = result.marks.len() + result.colors.len() > length / UNITS_PER_MARK;
    let mut offsets = if dense { Vec::with_capacity(length + 1) } else { Vec::new() };
    let mut pieces = if dense { Vec::new() } else { Vec::with_capacity(blocks.len() * 2 + 1) };
    let mut output = Vec::with_capacity(length + 2 * blocks.len());
    let mut after_block = false;
    let mut inserted = false;
    let mut append = |range: Range<usize>, block: bool| {
        if range.is_empty() {
            return;
        }
        let mut upper = output.len();
        if (block || after_block) && output.last().is_some_and(|&u| !newline(u)) && !newline(units[range.start]) {
            output.push(T::from(10));
            inserted = true;
        }
        after_block = block;
        if dense {
            offsets.resize(range.start, Boundary { lower: output.len(), upper });
            for &unit in &units[range] {
                offsets.push(Boundary { lower: output.len(), upper });
                output.push(unit);
                upper = output.len();
            }
        } else {
            pieces.push(Piece { input: range.clone(), output: output.len() });
            output.extend_from_slice(&units[range]);
        }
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
    append(cursor..length, false);
    if !inserted && output.len() == length {
        return None;
    }
    if dense {
        offsets.resize(length + 1, Boundary { lower: output.len(), upper: output.len() });
    }
    let map = |mark: &mut Mark| {
        let r = clip(&mark.range, length as i64);
        let range = r.start as usize..r.end as usize;
        let shifted = if dense {
            offsets[range.start].lower..offsets[range.end].upper
        } else if let Some(span) = mapped(&pieces, range) {
            span
        } else {
            return false;
        };
        mark.range = shifted.start as i64..shifted.end as i64;
        !mark.range.is_empty()
    };
    result.marks.retain_mut(map);
    result.colors.retain_mut(map);
    Some(output)
}
