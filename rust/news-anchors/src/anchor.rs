use crate::{Frame, Rows, larger, smaller};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Scroll {
    Keep,
    SaveVisible,
    Top,
    Bottom(u64),
}

impl Scroll {
    pub fn keeps_position(&self) -> bool {
        matches!(self, Self::Keep | Self::SaveVisible)
    }
}

/// What a waiting change of the list removes and replaces; `updated` is (index, id, height).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Update {
    pub deleted: Vec<usize>,
    pub updated: Vec<(usize, u64, f64)>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ModeAnchor {
    pub id: u64,
    pub screen_top: Option<f64>,
    pub line: f64,
    pub fraction: f64,
}

fn fraction(line: f64, top: f64, height: f64) -> f64 {
    smaller(1.0, larger(0.0, (line - top) / larger(1.0, height)))
}

impl ModeAnchor {
    pub fn top(&self, height: f64) -> f64 {
        self.screen_top.unwrap_or(self.line - self.fraction * height)
    }

    pub fn moved(&self, dy: f64) -> Self {
        Self { screen_top: self.screen_top.map(|top| top + dy), line: self.line + dy, ..*self }
    }

    pub fn of(rows: &Rows, id: u64, line: f64, shown: f64, keeps_top: bool, document_offset: f64) -> Option<Self> {
        let (index, offset) = rows.place(id)?;
        let top = offset - document_offset;
        let fraction = fraction(line + shown, top, rows.heights[index]);
        Some(Self { id, screen_top: keeps_top.then_some(top), line: line + shown, fraction })
    }
}

/// Whether the position is still held after a change.
pub fn holds(scroll: Scroll, scroll_offset: f64) -> bool {
    match scroll {
        Scroll::SaveVisible => true,
        Scroll::Keep => scroll_offset > 0.5,
        Scroll::Top | Scroll::Bottom(_) => false,
    }
}

/// The row under the reading line when it is no longer `first`, and where it is shown.
pub fn reading_row(first: usize, offset: f64, offsets: &[f64], heights: &[f64], frame: &Frame) -> Option<(usize, f64)> {
    if first >= offsets.len() || offsets.len() != heights.len() {
        return None;
    }
    let mut index = first;
    while index + 1 < offsets.len() && offset + offsets[index] - offsets[first] + heights[index] <= frame.reading_line()
    {
        index += 1;
    }
    (index != first).then(|| (index, offset + offsets[index] - offsets[first]))
}

/// Whether the hold of a row is over.
pub fn ends(
    wanted: f64,
    placed: Option<f64>,
    row_top: Option<f64>,
    is_gone: bool,
    scroll_offset: f64,
    max_offset: f64,
) -> bool {
    let is_placed = placed.is_some_and(|placed| (placed - wanted).abs() < 0.5);
    let is_near_top = row_top.is_some_and(|top| (top - wanted).abs() < 1.0);
    is_placed || is_near_top || is_gone || (max_offset > 0.0 && scroll_offset >= max_offset - 0.5)
}

pub(crate) fn top_row(rows: &Rows, document_offset: f64, top_inset: f64) -> Option<(usize, f64)> {
    let index = rows.first_row_below(document_offset + top_inset + 0.5)?;
    Some((index, rows.offsets[index] - document_offset))
}

/// The key and screen offset to keep while the changes are applied. `keys` answers
/// what Swift's `key` closure answers for each row.
pub fn anchor_through(
    rows: &Rows,
    keys: &[Option<i64>],
    changes: &[Update],
    line: Option<f64>,
    document_offset: f64,
    top_inset: f64,
) -> Option<(i64, f64)> {
    if document_offset.partial_cmp(&0.5) != Some(std::cmp::Ordering::Greater) {
        return None;
    }
    let key = |index: usize| keys.get(index).copied().flatten();
    if let Some(line) = line
        && let Some(index) = rows.first_row_below(document_offset + line)
        && let Some(key) = key(index)
        && !changes.iter().any(|change| change.deleted.contains(&index))
    {
        let (id, old) = (rows.ids[index], rows.heights[index]);
        let updated = changes.iter().flat_map(|change| &change.updated);
        let height = updated.rev().find(|(_, other, _)| *other == id).map_or(old, |&(_, _, height)| height);
        return Some((key, line - fraction(line, rows.offsets[index] - document_offset, old) * height));
    }
    let (index, screen_top) = top_row(rows, document_offset, top_inset)?;
    Some((key(index)?, screen_top))
}
