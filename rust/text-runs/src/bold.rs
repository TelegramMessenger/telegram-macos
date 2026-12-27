use crate::replacements::{Mark, utf16_len};
use std::borrow::Cow;
use std::ops::Range;
use telegram_characters::extends_the_last;

const MARKER: usize = "**".len();

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Piece {
    pub span: usize,
    pub source: usize,
    pub lower: usize,
    pub upper: usize,
    pub bold: bool,
}

#[derive(Debug, PartialEq)]
pub struct Bold<'a> {
    pub text: Cow<'a, str>,
    pub pieces: Vec<Piece>,
    pub ranges: Vec<Mark>,
}

struct Gap {
    bytes: Range<usize>,
    source: usize,
    length: usize,
}

pub fn bold<'a>(text: &'a str, spans: &[usize], ranges: &[Range<i64>]) -> Option<Bold<'a>> {
    let gaps = gaps(text);
    let last = gaps.last()?;
    let length = last.source + last.length;
    if spans.iter().try_fold(0usize, |n, &s| n.checked_add(s))? != length {
        return None;
    }
    let ranges = ranges
        .iter()
        .enumerate()
        .map(|(source, r)| Mark { source, range: moved(r.start, &gaps)..moved(r.end, &gaps) })
        .filter(|mark| mark.range.start < mark.range.end)
        .collect();
    if gaps.len() == 1 {
        let mut end = 0;
        let whole = |(span, &length): (usize, &usize)| {
            let lower = end;
            end += length;
            Piece { span, source: lower, lower, upper: end, bold: false }
        };
        return Some(Bold { text: text.into(), pieces: spans.iter().enumerate().map(whole).collect(), ranges });
    }
    let mut plain = String::with_capacity(text.len() - MARKER * (gaps.len() - 1));
    let mut pieces = Vec::with_capacity(gaps.len() + spans.len());
    let mut spans = spans.iter().copied().enumerate();
    let (mut span, mut span_end) = spans.next()?;
    for (i, gap) in gaps.iter().enumerate() {
        plain.push_str(&text[gap.bytes.clone()]);
        let removed = MARKER * i;
        let (mut at, end) = (gap.source, gap.source + gap.length);
        while at < end {
            while span_end <= at {
                let (next, length) = spans.next()?;
                span = next;
                span_end += length;
            }
            let upper = end.min(span_end);
            let bold = i % 2 == 1 && i + 1 < gaps.len();
            pieces.push(Piece { span, source: at, lower: at - removed, upper: upper - removed, bold });
            at = upper;
        }
    }
    Some(Bold { text: plain.into(), pieces, ranges })
}

fn gaps(text: &str) -> Vec<Gap> {
    let mut gaps = Vec::new();
    let (mut start, mut source, mut at) = (0, 0, 0);
    while let Some(star) = text[at..].find('*') {
        let star = at + star;
        at = star + 1;
        if text[at..].strip_prefix('*').is_some_and(|rest| !rest.starts_with(extends_the_last)) {
            let length = utf16_len(&text[start..star]) as usize;
            gaps.push(Gap { bytes: start..star, source, length });
            start = star + MARKER;
            source += length + MARKER;
            at = start;
        }
    }
    let length = utf16_len(&text[start..]) as usize;
    gaps.push(Gap { bytes: start..text.len(), source, length });
    gaps
}

fn moved(position: i64, gaps: &[Gap]) -> i64 {
    let before = gaps[1..].partition_point(|gap| (gap.source as i64) <= position);
    let end = gaps[before].source + gaps[before].length;
    let inside = if before + 1 < gaps.len() { (position - end as i64).max(0) } else { 0 };
    position - (MARKER * before) as i64 - inside
}
