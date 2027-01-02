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

#[inline(always)]
fn mask_unit(unit: u16) -> u16 {
    let x = usize::from(unit);
    let r = (x >> 8) + (x & 0xff);
    let r = (r >> 8) + (r & 0xff);
    DOTS[if r == 255 { 0 } else { r }]
}

fn mask(units: &mut [u16]) {
    for unit in units {
        *unit = mask_unit(*unit);
    }
}

pub fn conceal(text: &str, ranges: &[Range<i64>]) -> Vec<u16> {
    let mut units: Vec<u16> = if text.is_ascii() {
        text.bytes().map(u16::from).collect()
    } else {
        text.encode_utf16().collect()
    };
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
    if marks.len() <= 1 {
        return marks;
    }
    marks.sort_by_key(|m| m.range.start);
    let mut inline = [(0u32, 0usize); 16];
    let mut inline_len = 0usize;
    let mut last = HashMap::<u32, usize>::new();
    let mut use_map = false;
    let mut used = 0;
    for i in 0..marks.len() {
        let style = marks[i].style;
        let start = marks[i].range.start;
        let end = marks[i].range.end;
        if !marks[i].emoji {
            if use_map {
                if let Some(&j) = last.get(&style)
                    && marks[j].range.end >= start
                {
                    if end > marks[j].range.end {
                        marks[j].range.end = end;
                    }
                    continue;
                }
                last.insert(style, used);
            } else {
                let mut found = None;
                for (slot_style, slot_idx) in &mut inline[..inline_len] {
                    if *slot_style == style {
                        found = Some(slot_idx);
                        break;
                    }
                }
                if let Some(slot_idx) = found {
                    let j = *slot_idx;
                    if marks[j].range.end >= start {
                        if end > marks[j].range.end {
                            marks[j].range.end = end;
                        }
                        continue;
                    }
                    *slot_idx = used;
                } else if inline_len < inline.len() {
                    inline[inline_len] = (style, used);
                    inline_len += 1;
                } else {
                    use_map = true;
                    last.reserve(inline_len + 8);
                    for &(s, idx) in &inline[..inline_len] {
                        last.insert(s, idx);
                    }
                    last.insert(style, used);
                }
            }
        }
        if i != used {
            marks.swap(i, used);
        }
        used += 1;
    }
    marks.truncate(used);
    marks
}
