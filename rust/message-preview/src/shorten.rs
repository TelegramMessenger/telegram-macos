use crate::table::{COMBINING, HIDDEN, MARK, ORDERED, bits};
use crate::walk::Walk;
use std::ops::Range;
use telegram_characters::combining_class;

const PER_LINE: usize = 400;
const MARKS_KEPT: usize = 4;
const LONG_RUN: usize = 4;
const SHORTEST_LONG_RUN: usize = (LONG_RUN + 1) * 2;

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct Shortened {
    pub end: usize,
    pub removed: Vec<Range<usize>>,
}

struct Places<'a> {
    ranges: &'a [Range<usize>],
    in_order: Option<bool>,
}

impl<'a> Places<'a> {
    fn around(&mut self, unit: usize) -> Option<&'a Range<usize>> {
        let ranges = self.ranges;
        let in_order = *self.in_order.get_or_insert_with(|| {
            ranges.iter().all(|range| range.start <= range.end)
                && ranges.windows(2).all(|pair| pair[0].end <= pair[1].start)
        });
        let first = if in_order { ranges.partition_point(|range| range.end <= unit) } else { 0 };
        let last = if in_order { ranges.len().min(first + 1) } else { ranges.len() };
        ranges[first..last].iter().find(|range| range.contains(&unit))
    }
}

pub fn shorten(text: &str, lines: usize, emoji: &[Range<usize>]) -> Shortened {
    let limit = lines.max(1).saturating_mul(PER_LINE);
    cut(text, limit, limit, emoji)
}

pub(crate) fn cut(text: &str, limit: usize, budget: usize, emoji: &[Range<usize>]) -> Shortened {
    let mut places = Places { ranges: emoji, in_order: None };
    let mut walk = Walk::new(text);
    let mut removed = Vec::new();
    let (mut shown, mut marks, mut end) = (0, 0, 0);
    while shown < limit {
        shown += walk.plain(limit - shown);
        end = walk.unit;
        if shown == limit {
            break;
        }
        let Some(mut stop) = walk.end() else { break };
        let before = removed.len();
        let (mut base, mut visible, mut kept, mut most) = (false, false, 0, MARKS_KEPT);
        let (mut from, mut place, mut gap) = (end, None, None);
        while let Some(letter) = walk.letter(walk.at) {
            let unit = walk.unit;
            if walk.at == stop {
                let Some(next) = walk.end_with_mark(letter) else { break };
                (stop, from, place) = (next, unit, None);
            }
            let mark = letter.bits & COMBINING != 0;
            if letter.bits & (HIDDEN | COMBINING | MARK) == 0 {
                (base, most) = (true, kept + MARKS_KEPT);
            }
            base |= unit == from && letter.bits & (HIDDEN | COMBINING) == 0;
            if mark
                && (!base || kept >= most)
                && !place.get_or_insert_with(|| places.around(from)).is_some_and(|range| range.contains(&unit))
            {
                gap.get_or_insert(unit);
            } else {
                removed.extend(gap.take().map(|from| from..unit));
                kept += usize::from(mark);
                visible |= letter.bits & HIDDEN == 0;
            }
            walk.pass(letter);
        }
        if marks + kept > budget {
            removed.truncate(before);
            break;
        }
        removed.extend(gap.map(|from| from..walk.unit));
        marks += kept;
        shown += usize::from(visible);
        end = walk.unit;
    }
    if end > 0
        && (end < walk.unit || walk.at < text.len())
        && let Some(place) = places.around(end - 1)
    {
        end = end.max(place.end);
    }
    Shortened { end, removed }
}

fn is_ordered(letter: &char) -> bool {
    bits(*letter) & ORDERED != 0
}

pub fn sorted_marks(text: &str) -> Option<String> {
    let bytes = text.as_bytes();
    let mut from = 0;
    while from + SHORTEST_LONG_RUN <= bytes.len() {
        let mut at = from + SHORTEST_LONG_RUN - 1;
        if bytes[at] < 0x80 {
            from = at + 1;
            continue;
        }
        while (bytes[at] & 0xC0) == 0x80 {
            at -= 1;
        }
        let letter = text[at..].chars().next()?;
        if !is_ordered(&letter) {
            from = at + letter.len_utf8();
            continue;
        }
        from = at - text[from..at].chars().rev().take_while(is_ordered).map(char::len_utf8).sum::<usize>();
        let (mut count, mut last, mut mixed) = (0, 0, false);
        for mark in text[from..].chars().take_while(is_ordered) {
            let class = combining_class(mark);
            mixed |= last > class;
            last = class;
            count += 1;
            from += mark.len_utf8();
        }
        if mixed && count > LONG_RUN {
            return Some(sort_marks(text));
        }
    }
    None
}

fn sort_marks(text: &str) -> String {
    let mut sorted = String::with_capacity(text.len());
    let mut run = Vec::new();
    for letter in text.chars().map(Some).chain([None]) {
        if let Some(mark) = letter.filter(is_ordered) {
            run.push((combining_class(mark), mark));
            continue;
        }
        if run.len() > LONG_RUN {
            run.sort_by_key(|&(class, _)| class);
        }
        sorted.extend(run.drain(..).map(|(_, mark)| mark).chain(letter));
    }
    sorted
}
