#![forbid(unsafe_code)]

use std::ops::Range;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PreviewEdits {
    ranges: Vec<Range<i64>>,
    indices: Vec<usize>,
    source: Vec<u16>,
    ends: Vec<i64>,
}

pub fn offsets(location: i64, length: i64) -> Range<i64> {
    location..location.saturating_add(length.max(0))
}

fn clamped(range: &Range<i64>, limits: Range<i64>) -> Range<i64> {
    let lower = range.start.clamp(limits.start, limits.end);
    lower..range.end.clamp(limits.start, limits.end).max(lower)
}

fn position(ranges: &[Range<i64>], is_before: impl Fn(&Range<i64>) -> bool) -> usize {
    let (mut lower, mut upper) = (0, ranges.len());
    while lower < upper {
        let middle = lower + (upper - lower) / 2;
        if is_before(&ranges[middle]) {
            lower = middle + 1;
        } else {
            upper = middle;
        }
    }
    lower
}

pub fn pieces(range: Range<i64>, cuts: &[Range<i64>]) -> Vec<Range<i64>> {
    map_pieces(range, cuts, |_, piece| piece)
}

fn map_pieces(
    range: Range<i64>,
    cuts: &[Range<i64>],
    map: impl Fn(usize, Range<i64>) -> Range<i64>,
) -> Vec<Range<i64>> {
    let mut pieces = Vec::new();
    let mut lower = range.start;
    let mut next = position(cuts, |cut| cut.end <= lower);
    for cut in &cuts[next..] {
        if cut.start >= range.end {
            break;
        }
        if lower < cut.start {
            pieces.push(map(next, lower..cut.start));
        }
        lower = cut.end;
        next += 1;
    }
    if lower < range.end {
        pieces.push(map(next, lower..range.end));
    }
    pieces
}

impl PreviewEdits {
    pub fn new(back_to_front: &[(Range<i64>, &str)], text: &mut Vec<u16>) -> Option<Self> {
        let mut free = 0..text.len() as i64;
        let mut ranges = Vec::new();
        let mut indices = Vec::new();
        for (index, (range, _)) in back_to_front.iter().enumerate() {
            let range = clamped(range, free.clone());
            if range.is_empty() {
                continue;
            }
            free = 0..range.start;
            ranges.push(range);
            indices.push(index);
            if free.end == 0 {
                break;
            }
        }
        if ranges.is_empty() {
            return None;
        }
        ranges.reverse();
        indices.reverse();
        let source = std::mem::take(text);
        text.reserve(source.len());
        let mut ends = Vec::with_capacity(ranges.len());
        let mut cursor = 0;
        for (&index, range) in indices.iter().zip(&ranges) {
            text.extend_from_slice(&source[cursor..range.start as usize]);
            text.extend(back_to_front[index].1.encode_utf16());
            ends.push(text.len() as i64);
            cursor = range.end as usize;
        }
        text.extend_from_slice(&source[cursor..]);
        Some(Self { ranges, indices, source, ends })
    }

    pub fn remove(ranges: &[Range<i64>], text: &mut String) -> Option<Self> {
        if ranges.is_empty() {
            return None;
        }
        let ascii = text.is_ascii();
        let mut units: Vec<u16> = if ascii {
            text.bytes().map(u16::from).collect()
        } else {
            text.encode_utf16().collect()
        };
        let splits = |bound: i64| {
            usize::try_from(bound)
                .ok()
                .and_then(|bound| units.get(bound))
                .is_some_and(|unit| (0xDC00..=0xDFFF).contains(unit))
        };
        let whole: Vec<(Range<i64>, &str)> = ranges
            .iter()
            .rev()
            .filter(|range| !splits(range.start) && !splits(range.end))
            .map(|range| (range.clone(), ""))
            .collect();
        let edits = Self::new(&whole, &mut units)?;
        *text = if ascii {
            String::from_utf8(units.into_iter().map(|unit| unit as u8).collect()).ok()?
        } else {
            String::from_utf16_lossy(&units)
        };
        Some(edits)
    }

    pub fn ranges(&self) -> &[Range<i64>] {
        &self.ranges
    }

    pub fn indices(&self) -> &[usize] {
        &self.indices
    }

    pub fn original(&self, range: Range<i64>) -> Option<String> {
        let start = usize::try_from(range.start).ok()?;
        let end = usize::try_from(range.end).ok()?;
        let units = self.source.get(start..end)?;
        if units.iter().all(|&unit| unit < 128) {
            return String::from_utf8(units.iter().map(|&unit| unit as u8).collect()).ok();
        }
        Some(String::from_utf16_lossy(units))
    }

    pub fn remap(&self, range: Range<i64>) -> Option<Range<i64>> {
        let mark = clamped(&range, 0..self.source.len() as i64);
        let result = self.offset(mark.start)..self.offset(mark.end);
        (!result.is_empty()).then_some(result)
    }

    pub fn remaining(&self, range: Range<i64>) -> Vec<Range<i64>> {
        let mark = clamped(&range, 0..self.source.len() as i64);
        map_pieces(mark, &self.ranges, |next, piece| {
            let shift = if next == 0 { 0 } else { self.ends[next - 1] - self.ranges[next - 1].end };
            piece.start + shift..piece.end + shift
        })
    }

    pub fn moved(&self, mark: Range<i64>, stretches: bool, deletes: bool, whole: bool) -> Vec<Range<i64>> {
        let parts = if stretches || deletes {
            self.remap(mark.clone()).into_iter().collect()
        } else {
            self.remaining(mark.clone())
        };
        let intact = matches!(parts.as_slice(), [part] if part.end - part.start == mark.end - mark.start);
        if !stretches && whole && !intact {
            return Vec::new();
        }
        parts
    }

    fn offset(&self, index: i64) -> i64 {
        if index <= self.ranges[0].start {
            return index;
        }
        let last = self.ranges.len() - 1;
        if index >= self.ranges[last].end {
            return self.ends[last] + (index - self.ranges[last].end);
        }
        match position(&self.ranges, |range| range.start < index) {
            0 => index,
            next => self.ends[next - 1] + (index - self.ranges[next - 1].end).max(0),
        }
    }
}
