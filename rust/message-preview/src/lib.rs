#![forbid(unsafe_code)]

mod letters;
mod page;
mod shorten;
mod table;
#[cfg(test)]
mod tests;
mod walk;
pub use shorten::{Shortened, shorten, sorted_marks};
pub use page::{Emoji, Item, OwnedItem, OwnedPart, Part, Preview, preview, preview_owned};

use std::collections::HashMap;
use std::ops::Range;

const DOTS: [u16; 255] = {
    let mut dots = [0; 255];
    let mut index = 0;
    let mut count = 1;
    while count <= 8 {
        let mut bits = 1u16;
        while bits < 256 {
            if bits.count_ones() == count {
                dots[index] = 0x2800 + bits;
                index += 1;
            }
            bits += 1;
        }
        count += 1;
    }
    dots
};

fn mask(units: &mut [u16]) {
    for unit in units {
        *unit = DOTS[usize::from(*unit) % DOTS.len()];
    }
}

pub fn conceal(text: &str, ranges: &[Range<i64>]) -> Vec<u16> {
    let mut units: Vec<_> = text.encode_utf16().collect();
    for range in ranges {
        let Ok(start) = usize::try_from(range.start) else { continue };
        let end = usize::try_from(range.end.max(0)).unwrap_or(usize::MAX).min(units.len());
        if start >= end {
            continue;
        }
        if start > 0 && matches!(units[start], 0xdc00..=0xdfff) {
            units[start - 1] = 0xfffd;
        }
        if end < units.len() && matches!(units[end - 1], 0xd800..=0xdbff) {
            units[end] = 0xfffd;
        }
        mask(&mut units[start..end]);
    }
    units
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Mark {
    pub range: Range<usize>,
    pub style: u32,
    pub emoji: bool,
}

pub fn coalesced(mut marks: Vec<Mark>) -> Vec<Mark> {
    marks.sort_by_key(|m| m.range.start);
    let mut last = HashMap::<u32, usize>::new();
    let mut used = 0;
    for i in 0..marks.len() {
        let mark = &marks[i];
        if !mark.emoji {
            if let Some(&j) = last.get(&mark.style)
                && marks[j].range.end >= mark.range.start
            {
                marks[j].range.end = marks[j].range.end.max(mark.range.end);
                continue;
            }
            last.insert(mark.style, used);
        }
        marks.swap(i, used);
        used += 1;
    }
    marks.truncate(used);
    marks
}
