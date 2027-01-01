use crate::Kind;
use std::ops::Range;

const TICK: u16 = 96;
pub const LIMIT: usize = 16_384;

pub fn space(u: u16) -> bool {
    matches!(u, 9..=13 | 32 | 0x85 | 0xa0 | 0x1680 | 0x2000..=0x200a | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000)
}

fn trailing(u: u16) -> bool {
    space(u) || matches!(u, 46 | 44 | 58 | 63 | 33 | 59)
}

fn quote(u: u16) -> bool {
    matches!(u, 0x22 | 0x27 | 0xab | 0xbb | 0x2018..=0x201a | 0x201c..=0x201e | 0x2039 | 0x203a)
}

fn east_asian_mark(u: u16) -> bool {
    matches!(u, 0x3001 | 0x3002 | 0xff01 | 0xff0c | 0xff1a | 0xff1b | 0xff1f)
}

fn before_code(u: u16) -> bool {
    matches!(u, 40 | 91 | 123 | 0x200b | 0x300c | 0x300e | 0x3010 | 0xff08) || east_asian_mark(u) || quote(u)
}

fn after_code(u: u16) -> bool {
    matches!(u, 41 | 93 | 125 | 0x200b | 0x300d | 0x300f | 0x3011 | 0xff09)
        || matches!(u, 0x060c | 0x061b | 0x061f | 0x06d4 | 0x0964 | 0x0965 | 0x2026)
        || east_asian_mark(u)
        || quote(u)
}

fn direction(u: u16) -> bool {
    matches!(u, 0x200e | 0x200f | 0x2066..=0x2069)
}

fn fences(text: &[u16]) -> Vec<Match> {
    let mut matches = Vec::new();
    let mut ends = Vec::new();
    let mut i = text.len();
    while i > 0 {
        let end = i;
        i -= 1;
        if text[i] != TICK {
            continue;
        }
        while i > 0 && text[i - 1] == TICK {
            i -= 1;
        }
        let run = end - i;
        if run >= 3 {
            if ends.len() <= run {
                ends.resize(run + 1, 0);
            }
            for width in [run, 4, 3] {
                if width <= run {
                    let close = if run > width * 2 { end } else { ends[width] };
                    if close != 0 {
                        matches.push(Match { full: i..close, body: i + width..close - width, kind: Kind::Pre });
                        break;
                    }
                }
            }
            ends[3..=run].fill(end);
        }
    }
    matches
}

pub struct Match {
    pub full: Range<usize>,
    pub body: Range<usize>,
    pub kind: Kind,
}

struct Scanner<'a> {
    text: &'a [u16],
    inline: [usize; 5],
    fences: Option<Vec<Match>>,
    cursor: usize,
}

fn scanner(text: &[u16]) -> Scanner<'_> {
    Scanner { text, inline: [0; 5], fences: None, cursor: 0 }
}

pub fn scan(text: &[u16]) -> impl Iterator<Item = Match> + '_ {
    scanner(if text.len() <= LIMIT { text } else { &[] })
}

fn wide_fence(text: &[u16]) -> Vec<u16> {
    let mut end = text.len();
    while end > 0 {
        let run = text[..end].iter().rev().take_while(|&&u| u == TICK).count();
        if run >= 4 {
            let language = text[end..].iter().position(|&u| u == 10).map(|stop| &text[end..end + stop]);
            let opens = language.is_some_and(|word| word.iter().all(|&u| u8::try_from(u).is_ok_and(|b| b.is_ascii_alphanumeric())));
            if opens && (end == run || text[end - run - 1] == 10) {
                return [&[10][..], &text[end - run..end]].concat();
            }
            break;
        }
        end -= run.max(1);
    }
    Vec::new()
}

pub fn ends_in_code(mut text: Vec<u16>) -> bool {
    let len = text.len();
    let Some(last) = len.checked_sub(1) else { return false };
    let wide = wide_fence(&text);
    for closing in [&[TICK][..], &[10, TICK, TICK, TICK], &wide] {
        text.truncate(len);
        text.extend_from_slice(closing);
        if scanner(&text).any(|m| matches!(m.kind, Kind::Code | Kind::Pre) && m.body.contains(&last)) {
            return true;
        }
    }
    false
}

impl Iterator for Scanner<'_> {
    type Item = Match;

    fn next(&mut self) -> Option<Match> {
        let found = self.find_match()?;
        self.cursor = found.full.end + usize::from(self.text.get(found.full.end).is_some_and(|&u| trailing(u)));
        Some(found)
    }
}

impl Scanner<'_> {
    #[inline(never)]
    fn fence(&mut self, start: usize) -> Option<Match> {
        let text = self.text;
        if self.fences.is_none() && text.get(start + 3) != Some(&TICK) {
            let mut last = start + 6;
            while last < text.len() {
                if text[last] != TICK {
                    last += 3;
                } else if text[last - 1] != TICK {
                    last += 2;
                } else if text[last - 2] != TICK {
                    last += 1;
                } else {
                    let mut end = last + 1;
                    while text.get(end) == Some(&TICK) {
                        end += 1;
                    }
                    return Some(Match { full: start..end, body: start + 3..end - 3, kind: Kind::Pre });
                }
            }
            return None;
        }
        let fences = self.fences.get_or_insert_with(|| fences(text));
        while fences.last().is_some_and(|m| m.full.start < start) {
            fences.pop();
        }
        if fences.last().is_some_and(|m| m.full.start == start) { fences.pop() } else { None }
    }

    fn find_match(&mut self) -> Option<Match> {
        let cursor = self.cursor;
        let text = self.text;
        for i in cursor..text.len() {
            let unit = text[i];
            let (slot, kind) = match unit {
                TICK => (0, Kind::Code),
                42 => (1, Kind::Bold),
                95 => (2, Kind::Italic),
                126 => (3, Kind::Strike),
                124 => (4, Kind::Spoiler),
                _ => continue,
            };
            let leading = i == cursor
                || space(text[i - 1])
                || (unit == TICK
                    && text[cursor..i]
                        .iter()
                        .rfind(|&&u| !direction(u))
                        .is_none_or(|&u| space(u) || before_code(u)));
            if unit == TICK
                && (i == cursor || text[i - 1] != TICK)
                && text.get(i + 1..i + 3) == Some(&[TICK, TICK])
                && let Some(found) = self.fence(i)
            {
                return Some(found);
            }
            if !leading || (unit != TICK && text.get(i + 1) != Some(&unit)) {
                continue;
            }
            let width = if unit == TICK { 1 } else { 2 };
            let body = i + width;
            if body >= text.len() || text[body] == 10 {
                continue;
            }
            let close = &mut self.inline[slot];
            if *close <= body {
                *close = body + 1;
                while *close < text.len() && text[*close] != 10 {
                    if text.get(*close..*close + width) == Some(&text[i..body])
                        && text[*close + width..]
                            .iter()
                            .find(|&&u| unit != TICK || !direction(u))
                            .is_none_or(|&u| trailing(u) || (unit == TICK && after_code(u)))
                    {
                        break;
                    }
                    *close += 1;
                }
            }
            if *close < text.len() && text[*close] != 10 {
                return Some(Match { full: i..*close + width, body: body..*close, kind });
            }
        }
        None
    }
}
