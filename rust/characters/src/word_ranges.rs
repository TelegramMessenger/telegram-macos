use std::ops::Range;

use super::word_data::WORDS;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Kind {
    Letter,
    Hebrew,
    Digit,
    Connector,
    MidLetter,
    MidNum,
    MidBoth,
    Quote,
    DoubleQuote,
    Extend,
    Joiner,
    Break,
}

const SMALL: usize = 0x800;

static LOW: [Option<Kind>; SMALL] = {
    let mut table = [None; SMALL];
    let mut i = 0;
    let mut range = 0;
    while i < SMALL {
        while WORDS[range].1 < i as u32 {
            range += 1;
        }
        if WORDS[range].0 <= i as u32 {
            table[i] = Some(WORDS[range].2);
        }
        i += 1;
    }
    table
};

#[inline]
fn kind_high(code: u32) -> Option<Kind> {
    let &(first, _, property) = WORDS.get(WORDS.partition_point(|&(_, end, _)| end < code))?;
    (code >= first).then_some(property)
}

fn unit_kind_high(text: &[u16], i: usize) -> Option<(Kind, usize)> {
    let u = text[i];
    if !(0xD800..=0xDFFF).contains(&u) {
        return kind_high(u32::from(u)).map(|k| (k, 1));
    }
    if u >= 0xDC00 {
        return None;
    }
    let low = *text.get(i + 1)?;
    if !(0xDC00..=0xDFFF).contains(&low) {
        return None;
    }
    let code = 0x10000 + ((u32::from(u - 0xD800) << 10) | u32::from(low - 0xDC00));
    kind_high(code).map(|k| (k, 2))
}

#[inline(always)]
fn decode_unit(text: &[u16], i: usize) -> Option<(u16, Kind, usize)> {
    let u = text[i];
    if u < SMALL as u16 {
        LOW[u as usize].map(|k| (u, k, 1))
    } else {
        unit_kind_high(text, i).map(|(k, w)| (u, k, w))
    }
}

#[inline(always)]
fn is_low_kind(unit: u16, wanted: Kind) -> bool {
    unit < SMALL as u16 && LOW[unit as usize] == Some(wanted)
}

fn scan<const TRACK_SEP: bool>(
    text: &[u16],
    base: usize,
    mut emit: impl FnMut(Range<usize>, bool, bool),
) -> Option<()> {
    use Kind::*;
    let len = text.len();
    if len == 0 {
        return Some(());
    }
    let mut i = 0;
    let mut start = base;
    let mut last = Break;
    let mut letter = false;
    let mut number = false;
    let mut has_sep = false;
    let (mut u, mut current, mut width) = decode_unit(text, 0)?;
    loop {
        let at = base + i;
        let end = at + width;
        match current {
            Letter => {
                letter = true;
                last = Letter;
                i += width;
                while i < len && is_low_kind(text[i], Letter) {
                    i += 1;
                }
                if i >= len {
                    emit(start..base + i, true, has_sep);
                    return Some(());
                }
                (u, current, width) = decode_unit(text, i)?;
                continue;
            }
            Hebrew => {
                letter = true;
                last = Hebrew;
                i += width;
                while i < len && is_low_kind(text[i], Hebrew) {
                    i += 1;
                }
                if i >= len {
                    emit(start..base + i, true, has_sep);
                    return Some(());
                }
                (u, current, width) = decode_unit(text, i)?;
                continue;
            }
            Digit => {
                number = true;
                last = Digit;
                i += width;
                while i < len && is_low_kind(text[i], Digit) {
                    i += 1;
                }
                if i >= len {
                    emit(start..base + i, letter, has_sep);
                    return Some(());
                }
                (u, current, width) = decode_unit(text, i)?;
                continue;
            }
            Break => {
                if letter || number {
                    emit(start..at, letter, has_sep);
                    letter = false;
                    number = false;
                    has_sep = false;
                }
                last = Break;
                i += width;
                while i < len && is_low_kind(text[i], Break) {
                    i += 1;
                }
                if i >= len {
                    return Some(());
                }
                start = base + i;
                (u, current, width) = decode_unit(text, i)?;
                continue;
            }
            Connector => {
                if TRACK_SEP && u == u16::from(b'_') {
                    has_sep = true;
                }
            }
            Extend | Joiner => {
                if last == Connector || (current == Joiner && last != Break) {
                    return None;
                }
                if last == Break {
                    start = end;
                }
                i += width;
                if i >= len {
                    break;
                }
                (u, current, width) = decode_unit(text, i)?;
                continue;
            }
            _ => {
                let next_unit = if i + width < len {
                    Some(decode_unit(text, i + width)?)
                } else {
                    None
                };
                let next = next_unit.map_or(Break, |(_, k, _)| k);
                if matches!(next, Extend | Joiner) {
                    return None;
                }
                let joins = match (last, next) {
                    (Hebrew, Hebrew) if current == DoubleQuote => true,
                    (Letter | Hebrew, Letter | Hebrew) => matches!(current, MidLetter | MidBoth | Quote),
                    (Digit, Digit) => matches!(current, MidNum | MidBoth | Quote),
                    _ => false,
                };
                if joins {
                    if TRACK_SEP && u == u16::from(b'.') {
                        has_sep = true;
                    }
                    i += width;
                    match next_unit {
                        Some(info) => {
                            (u, current, width) = info;
                            continue;
                        }
                        None => break,
                    }
                }
                if letter || number {
                    let finish = if last == Hebrew && current == Quote { end } else { at };
                    emit(start..finish, letter, has_sep);
                    letter = false;
                    number = false;
                    has_sep = false;
                }
                start = end;
                last = current;
                i += width;
                match next_unit {
                    Some(info) => {
                        (u, current, width) = info;
                        continue;
                    }
                    None => break,
                }
            }
        }
        last = current;
        i += width;
        if i >= len {
            break;
        }
        (u, current, width) = decode_unit(text, i)?;
    }
    if letter || number {
        emit(start..base + i, letter, has_sep);
    }
    Some(())
}

pub fn word_ranges(text: &[u16], range: Range<usize>) -> Option<Vec<Range<usize>>> {
    let mut result = Vec::new();
    let start = range.start;
    scan::<false>(text.get(range)?, start, |word, _, _| result.push(word))?;
    Some(result)
}

pub fn search_tokens(text: &[u16]) -> Option<Vec<Range<usize>>> {
    let mut result = Vec::new();
    scan::<true>(text, 0, |range, letter, has_sep| {
        if !letter || !has_sep {
            result.push(range);
            return;
        }
        let mut start = range.start;
        for i in range.clone() {
            if text[i] == u16::from(b'.') || text[i] == u16::from(b'_') {
                if start < i {
                    result.push(start..i);
                }
                start = i + 1;
            }
        }
        if start < range.end {
            result.push(start..range.end);
        }
    })?;
    Some(result)
}

#[derive(Debug, PartialEq)]
pub struct TimedWord {
    pub range: Range<usize>,
    pub start: f64,
    pub end: f64,
}

pub fn cloud_words(text: &[u16], timestamps: &[(i32, i32)]) -> Option<Vec<TimedWord>> {
    let mut out = Vec::new();
    let mut time = 0.0_f64;
    let mut ranges = Vec::new();
    for (&(a, m), &(b, n)) in timestamps.iter().zip(timestamps.iter().skip(1)) {
        let Some(span) = text.get(a as usize..b as usize) else {
            return Some(Vec::new());
        };
        let start = time.max(f64::from(m) / 1000.0);
        time = start.max(f64::from(n) / 1000.0);
        if span.is_empty() || time == start {
            continue;
        }
        let mut total = 0;
        scan::<false>(span, a as usize, |r, _, _| {
            total += r.len();
            ranges.push(r);
        })?;
        let at = |offset: usize| start + (time - start) * offset as f64 / total as f64;
        let mut passed = 0;
        for range in ranges.drain(..) {
            let from = at(passed);
            passed += range.len();
            out.push(TimedWord { range, start: from, end: at(passed) });
        }
    }
    Some(out)
}
