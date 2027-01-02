use crate::{Item, Kind, Rect, Refusal, Row, Sample, Segment};
use std::collections::HashMap;
use std::ops::Range;
use telegram_text_reveal::{Content, Line};

pub struct Measured<'a> {
    pub frame: Rect,
    pub content: ContentKind<'a>,
}

pub enum ContentKind<'a> {
    Text(&'a [Line<'a>]),
    Thinking,
    Code(&'a [Line<'a>]),
    Other,
    Details { title: &'a [Line<'a>], title_bottom: f64, expanded_body: &'a [Measured<'a>] },
    Table { title: &'a [Measured<'a>], title_height: f64, cells: &'a [Cell<'a>] },
}

pub struct Cell<'a> {
    pub frame: Rect,
    pub content: &'a [Measured<'a>],
}

pub struct Group<'a> {
    pub id: Option<&'a str>,
    pub blocks: Range<i64>,
    pub no_animate: bool,
}

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub enum Key<'a> {
    Named(&'a str, usize),
    Anonymous(usize),
    Ungrouped(usize),
}

#[derive(Debug, PartialEq)]
pub struct Draft<'a> {
    pub key: Key<'a>,
    pub items: Range<usize>,
    pub counts: Range<usize>,
    pub no_animate: bool,
}

impl Draft<'_> {
    pub fn segment<'s>(&self, samples: &'s [Sample]) -> Segment<'s> {
        Segment { end: self.items.end, no_animate: self.no_animate, samples }
    }
}

pub struct Costs<'a> {
    pub total: usize,
    pub drafts: Vec<Draft<'a>>,
    pub entries: Vec<Entry<'a>>,
}

pub struct Entry<'a> {
    start: usize,
    end: usize,
    frame: Rect,
    data: Data<'a>,
}

enum Data<'a> {
    Text(&'a [Line<'a>]),
    Thinking,
    Code,
    Other,
    Table(f64, Vec<Row>),
    Details(f64, Vec<Entry<'a>>, Vec<Item<'a>>),
}

impl<'a> Entry<'a> {
    pub fn item(&'a mut self) -> Item<'a> {
        let kind = match &mut self.data {
            Data::Text(lines) => Kind::Text(lines),
            Data::Thinking => Kind::Thinking,
            Data::Code => Kind::Code,
            Data::Other => Kind::Other,
            Data::Table(height, rows) => Kind::Table { title_height: *height, rows },
            Data::Details(height, children, body) => {
                body.extend(children.iter_mut().map(Entry::item));
                Kind::Details { title_height: *height, body }
            }
        };
        Item { start: self.start, end: self.end, frame: self.frame, kind }
    }
}

fn rounded(width: f64) -> Result<usize, Refusal> {
    let value = width.round();
    if !(0.0..i64::MAX as f64).contains(&value) {
        return Err(Refusal::InvalidLayout);
    }
    Ok(value as usize)
}

fn ink(lines: &[Line<'_>]) -> Result<usize, Refusal> {
    let mut width = 0.;
    for line in lines {
        if !crate::geometry::valid_line(line) {
            return Err(Refusal::InvalidLayout);
        }
        match line.content {
            Content::Characters(chars) => {
                for c in chars {
                    width += c.width.max(0.);
                }
            }
            Content::Unmeasured { width: advance, .. } => width += advance,
        }
    }
    rounded(width)
}

fn add(cursor: &mut usize, amount: usize) -> Result<(), Refusal> {
    *cursor = cursor.checked_add(amount).filter(|v| *v <= i64::MAX as usize).ok_or(Refusal::Capacity)?;
    Ok(())
}

fn check(frame: Rect) -> Result<(), Refusal> {
    if !frame.valid() {
        return Err(Refusal::InvalidLayout);
    }
    Ok(())
}

fn sum(items: &[Measured<'_>], depth: usize) -> Result<usize, Refusal> {
    let mut cursor = 0;
    for item in items {
        measure(item, &mut cursor, depth)?;
    }
    Ok(cursor)
}

fn table_rows(cells: &[Cell<'_>], cursor: &mut usize, depth: usize) -> Result<Vec<Row>, Refusal> {
    let mut ordered = Vec::with_capacity(cells.len());
    for cell in cells {
        check(cell.frame)?;
        let cost = sum(cell.content, depth)?.max(rounded(cell.frame.width)?);
        ordered.push((cell.frame.y, cell.frame.bottom(), cost));
    }
    ordered.sort_unstable_by(|a, b| a.0.total_cmp(&b.0));
    let mut rows = Vec::new();
    for row in ordered.chunk_by(|a, b| a.0 == b.0) {
        let start = *cursor;
        let mut bottom = row[0].1;
        for &(_, y, cost) in row {
            bottom = bottom.max(y);
            add(cursor, cost)?;
        }
        rows.push(Row { start, bottom });
    }
    Ok(rows)
}

fn measure<'a>(item: &Measured<'a>, cursor: &mut usize, depth: usize) -> Result<Entry<'a>, Refusal> {
    if depth > 16 {
        return Err(Refusal::InvalidLayout);
    }
    check(item.frame)?;
    let start = *cursor;
    let data = match &item.content {
        ContentKind::Text(lines) => {
            add(cursor, ink(lines)?)?;
            Data::Text(lines)
        }
        ContentKind::Thinking => Data::Thinking,
        ContentKind::Code(lines) => {
            add(cursor, ink(lines)?)?;
            Data::Code
        }
        ContentKind::Other => {
            add(cursor, rounded(item.frame.width)?)?;
            Data::Other
        }
        ContentKind::Details { title, title_bottom, expanded_body } => {
            if !title_bottom.is_finite() {
                return Err(Refusal::InvalidLayout);
            }
            add(cursor, ink(title)?)?;
            let children =
                expanded_body.iter().map(|child| measure(child, cursor, depth + 1)).collect::<Result<_, _>>()?;
            Data::Details(*title_bottom, children, Vec::new())
        }
        ContentKind::Table { title, title_height, cells } => {
            if !title_height.is_finite() {
                return Err(Refusal::InvalidLayout);
            }
            add(cursor, sum(title, depth + 1)?)?;
            Data::Table(*title_height, table_rows(cells, cursor, depth + 1)?)
        }
    };
    Ok(Entry { start, end: *cursor, frame: item.frame, data })
}

pub fn prepare<'a>(blocks: &[&[Measured<'a>]], groups: &[Group<'a>]) -> Result<Costs<'a>, Refusal> {
    prepare_after(&[], blocks, groups)
}

pub fn prepare_after<'a>(prefix: &[(Rect, usize)], blocks: &[&[Measured<'a>]], groups: &[Group<'a>]) -> Result<Costs<'a>, Refusal> {
    let mut total = 0;
    let mut entries = Vec::new();
    let mut offsets = vec![0];
    for &(frame, end) in prefix {
        check(frame)?;
        if end < total || end > i64::MAX as usize {
            return Err(Refusal::InvalidLayout);
        }
        entries.push(Entry { start: total, end, frame, data: Data::Other });
        total = end;
        if !groups.is_empty() {
            offsets.push(entries.len());
        }
    }
    for block in blocks {
        entries.try_reserve(block.len()).map_err(|_| Refusal::Capacity)?;
        for item in *block {
            entries.push(measure(item, &mut total, 0)?);
        }
        if !groups.is_empty() {
            offsets.push(entries.len());
        }
    }
    let mut drafts = Vec::new();
    let mut occurrences = HashMap::new();
    let (mut anonymous, mut gaps, mut next) = (0, 0, 0);
    let mut append = |items: Range<usize>, key, no_animate| {
        let counts = entries[items.start].start..entries[items.end - 1].end;
        drafts.push(Draft { key, items, counts, no_animate });
    };
    for group in groups {
        let offset = |index| usize::try_from(index).ok().and_then(|i: usize| offsets.get(i)).copied();
        let Some(start) = offset(group.blocks.start) else { continue };
        let Some(end) = offset(group.blocks.end) else { continue };
        if start == end {
            continue;
        }
        if start < next || start > end {
            return Err(Refusal::InvalidSegments);
        }
        if next < start {
            append(next..start, Key::Ungrouped(gaps), false);
            gaps += 1;
        }
        let key = if let Some(id) = group.id {
            let occurrence = occurrences.entry(id).or_insert(0);
            let key = Key::Named(id, *occurrence);
            *occurrence += 1;
            key
        } else {
            anonymous += 1;
            Key::Anonymous(anonymous - 1)
        };
        append(start..end, key, group.no_animate);
        next = end;
    }
    if next > 0 && next < entries.len() {
        append(next..entries.len(), Key::Ungrouped(gaps), false);
    }
    Ok(Costs { total, drafts, entries })
}
