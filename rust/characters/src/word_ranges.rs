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

fn kind(c: char) -> Option<Kind> {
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
    let code = u32::from(c);
    if let Some(&property) = LOW.get(code as usize) {
        return property;
    }
    let &(first, _, property) = WORDS.get(WORDS.partition_point(|&(_, end, _)| end < code))?;
    (code >= first).then_some(property)
}

fn scan(text: &[u16], mut at: usize, mut emit: impl FnMut(Range<usize>, bool)) -> Option<()> {
    use Kind::*;
    let mut chars = char::decode_utf16(text.iter().copied()).peekable();
    let mut start = at;
    let mut last = Break;
    let mut letter = false;
    let mut number = false;
    while let Some(c) = chars.next() {
        let c = c.ok()?;
        let current = kind(c)?;
        let end = at + c.len_utf16();
        match current {
            Letter | Hebrew => letter = true,
            Digit => number = true,
            Connector => {}
            Extend | Joiner => {
                if last == Connector || (current == Joiner && last != Break) {
                    return None;
                }
                if last == Break {
                    start = end;
                }
                at = end;
                continue;
            }
            _ => {
                if current != Break {
                    let next = match chars.peek() {
                        Some(next) => kind(*next.as_ref().ok()?)?,
                        None => Break,
                    };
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
                        at = end;
                        continue;
                    }
                }
                if letter || number {
                    let finish = if last == Hebrew && current == Quote { end } else { at };
                    emit(start..finish, letter);
                }
                letter = false;
                number = false;
                start = end;
            }
        }
        last = current;
        at = end;
    }
    if letter || number {
        emit(start..at, letter);
    }
    Some(())
}

pub fn word_ranges(text: &[u16], range: Range<usize>) -> Option<Vec<Range<usize>>> {
    let mut result = Vec::new();
    let start = range.start;
    scan(text.get(range)?, start, |word, _| result.push(word))?;
    Some(result)
}

pub fn search_tokens(text: &[u16]) -> Option<Vec<Range<usize>>> {
    let mut result = Vec::new();
    scan(text, 0, |range, letter| {
        if !letter {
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
        scan(span, a as usize, |r, _| {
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
