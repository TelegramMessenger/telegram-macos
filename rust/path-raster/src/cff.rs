use crate::font::uint;
use std::collections::BTreeMap;
use std::ops::Range;

const MOST_GLYPHS: usize = 1 << 16;

pub fn index<Item>(
    bytes: &[u8],
    start: usize,
    spend: impl FnOnce(usize) -> bool,
    mut item: impl FnMut(Range<usize>) -> Option<Item>,
) -> Option<(Vec<Item>, usize)> {
    let count = uint(bytes, start, 2)?;
    if count == 0 {
        return Some((Vec::new(), start + 2));
    }
    let size = uint(bytes, start + 2, 1).filter(|size| (1..=4).contains(size))?;
    let base = start + 2 + (count + 1) * size;
    if !spend(count) || base >= bytes.len() {
        return None;
    }
    let mut ends = bytes.get(start + 3..start + 3 + (count + 1) * size)?.chunks_exact(size);
    let mut read = || Some(ends.next()?.iter().fold(0, |value, byte| value << 8 | usize::from(*byte)));
    let mut from = read()?;
    let mut items = Vec::with_capacity(count);
    for _ in 0..count {
        let to = read().filter(|to| *to >= from)?;
        items.push(item(base + from..base + to)?);
        from = to;
    }
    Some((items, base + from))
}

pub fn integer(bytes: &[u8], first: u8, at: &mut usize, missing: Option<i32>) -> Option<i32> {
    let mut read = |size: usize| {
        let value = uint(bytes, *at, size).map(|value| value as u32 as i32).or(missing);
        *at = at.saturating_add(size);
        value
    };
    let first = i32::from(first);
    match first {
        28 => read(2).map(|value| i32::from(value as i16)),
        29 => read(4),
        32..=246 => Some(first - 139),
        247..=250 => read(1).and_then(|value| ((first - 247) * 256 + 108).checked_add(value)),
        251..=254 => read(1).and_then(|value| ((251 - first) * 256 - 108).checked_sub(value)),
        _ => None,
    }
}

pub fn dictionary<Operand>(
    bytes: &[u8],
    range: Range<usize>,
    skips_unknown: bool,
    limit: usize,
    mut operand: impl FnMut(u8, &mut usize) -> Option<Operand>,
) -> Option<BTreeMap<usize, Vec<Operand>>> {
    let (mut entries, mut operands, mut at) = (BTreeMap::new(), Vec::new(), range.start);
    while at < range.end {
        let key = *bytes.get(at)?;
        at += 1;
        if key < 22 {
            let mut key = usize::from(key);
            if key == 12 {
                key = 1200 + uint(bytes, at, 1).unwrap_or(0);
                at += 1;
            }
            entries.insert(key, std::mem::take(&mut operands));
        } else if let Some(value) = operand(key, &mut at) {
            if operands.len() >= limit {
                return Some(entries);
            }
            operands.push(value);
        } else if !skips_unknown {
            return None;
        }
    }
    Some(entries)
}

pub fn charset(bytes: &[u8], start: usize, glyphs: usize) -> Vec<u32> {
    let mut ids = vec![0];
    let Some(format) = uint(bytes, start, 1) else { return ids };
    let (glyphs, size, mut at) = (glyphs.min(MOST_GLYPHS), format.min(2), start + 1);
    while ids.len() < glyphs {
        let (Some(first), Some(left)) = (uint(bytes, at, 2), uint(bytes, at + 2, size)) else { break };
        ids.extend(first as u32..=(first + left.min(glyphs - ids.len() - 1)) as u32);
        at += 2 + size;
    }
    ids
}

pub fn bias(count: usize) -> i32 {
    match count {
        ..1240 => 107,
        1240..33900 => 1131,
        _ => 32768,
    }
}

pub fn lines<Number: Copy + Default>(command: u8, stack: &[Number], mut line: impl FnMut([Number; 2])) {
    let zero = Number::default();
    if command == 5 {
        stack.as_chunks().0.iter().for_each(|step| line(*step));
    } else {
        for (index, step) in stack.iter().enumerate() {
            line(if (command == 6) == (index % 2 == 0) { [*step, zero] } else { [zero, *step] });
        }
    }
}

pub fn alternating_curves<Number: Copy + Default>(command: u8, stack: &[Number], mut curve: impl FnMut([Number; 6])) {
    let zero = Number::default();
    for (index, steps) in stack.as_chunks::<4>().0.iter().enumerate() {
        let last = if stack.len() == index * 4 + 5 { stack[index * 4 + 4] } else { zero };
        curve(if (command == 31) == (index % 2 == 0) {
            [steps[0], zero, steps[1], steps[2], last, steps[3]]
        } else {
            [zero, steps[0], steps[1], steps[2], steps[3], last]
        });
    }
}
