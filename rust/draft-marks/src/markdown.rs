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
    matches!(u, 0x22 | 0x27 | 0xab | 0xbb | 0x2018..=0x201a | 0x201c..=0x201e | 0x2039 | 0x203a | 0x301d..=0x301f)
}

fn east_asian_mark(u: u16) -> bool {
    matches!(u, 0x3001 | 0x3002 | 0xff01 | 0xff0c | 0xff1a | 0xff1b | 0xff1f)
}

fn bracket(u: u16, closing: bool) -> bool {
    let (first, side) = match u {
        0x5b | 0x7b | 0xff3b | 0xff5b => (0, 0),
        0x5d | 0x7d | 0xff3d | 0xff5d => (0, 1),
        0x28..=0x29 => (0x28, u),
        0x0f3a..=0x0f3d => (0x0f3a, u),
        0x169b..=0x169c => (0x169b, u),
        0x2045..=0x2046 => (0x2045, u),
        0x207d..=0x207e => (0x207d, u),
        0x208d..=0x208e => (0x208d, u),
        0x2308..=0x230b => (0x2308, u),
        0x2329..=0x232a => (0x2329, u),
        0x2768..=0x2775 => (0x2768, u),
        0x27c5..=0x27c6 => (0x27c5, u),
        0x27e6..=0x27ef => (0x27e6, u),
        0x2983..=0x2998 => (0x2983, u),
        0x29d8..=0x29db => (0x29d8, u),
        0x29fc..=0x29fd => (0x29fc, u),
        0x2e22..=0x2e29 => (0x2e22, u),
        0x2e55..=0x2e5c => (0x2e55, u),
        0x3008..=0x3011 => (0x3008, u),
        0x3014..=0x301b => (0x3014, u),
        0xfd3e..=0xfd3f => (0xfd3e, u),
        0xfe17..=0xfe18 => (0xfe17, u),
        0xfe35..=0xfe44 => (0xfe35, u),
        0xfe47..=0xfe48 => (0xfe47, u),
        0xfe59..=0xfe5e => (0xfe59, u),
        0xff08..=0xff09 => (0xff08, u),
        0xff5f..=0xff60 => (0xff5f, u),
        0xff62..=0xff63 => (0xff62, u),
        _ => return false,
    };
    (side.wrapping_sub(first) % 2 == 1) == closing
}

fn before_code(u: u16) -> bool {
    bracket(u, false) || matches!(u, 0xa1 | 0xbf | 0x200b) || east_asian_mark(u) || quote(u)
}

fn after_code(u: u16) -> bool {
    bracket(u, true)
        || u == 0x200b
        || matches!(u, 0x060c | 0x061b | 0x061f | 0x06d4 | 0x0964 | 0x0965 | 0x2026)
        || matches!(u, 0x0589 | 0x0f0d | 0x104b | 0x1362 | 0x1367 | 0x17d4 | 0x2025 | 0x203c | 0x2047..=0x2049)
        || matches!(u, 0xff0e | 0xff61 | 0xff64)
        || east_asian_mark(u)
        || quote(u)
}

fn invisible(u: u16) -> bool {
    matches!(u, 0xad | 0x034f | 0x061c | 0x180e | 0x200c..=0x200f | 0x202a..=0x202e | 0x2060..=0x2064 | 0x2066..=0x206f | 0xfeff)
}

fn collect_fence_runs(text: &[u16]) -> Vec<(usize, usize)> {
    let mut runs = Vec::new();
    let mut i = text.len();
    while i >= 3 {
        let end = if text[i - 3] != TICK {
            i -= 3;
            continue;
        } else if text[i - 2] != TICK {
            i - 2
        } else if text[i - 1] != TICK {
            i - 1
        } else {
            i
        };
        let mut start = i - 3;
        while start > 0 && text[start - 1] == TICK {
            start -= 1;
        }
        if end - start >= 3 {
            runs.push((start, end));
        }
        i = start.saturating_sub(1);
    }
    runs
}

fn fences_from_runs(runs: &[(usize, usize)], closing_end: usize, closing_width: usize) -> Vec<Match> {
    let mut matches = Vec::new();
    let mut max_run = closing_width;
    for &(start, end) in runs {
        max_run = max_run.max(end - start);
    }
    let mut ends_stack = [0usize; 16];
    let mut ends_heap = Vec::new();
    let ends = if max_run < ends_stack.len() {
        &mut ends_stack[..=max_run]
    } else {
        ends_heap.resize(max_run + 1, 0);
        &mut ends_heap[..]
    };
    if closing_width >= 3 {
        ends[3..=closing_width].fill(closing_end);
    }
    for &(start, end) in runs {
        let run = end - start;
        for width in [run, 4, 3] {
            if width <= run {
                let close = if run > width * 2 { end } else { ends[width] };
                if close != 0 {
                    matches.push(Match { full: start..close, body: start + width..close - width, kind: Kind::Pre });
                    break;
                }
            }
        }
        ends[3..=run].fill(end);
    }
    matches
}

fn fences(text: &[u16]) -> Vec<Match> {
    fences_from_runs(&collect_fence_runs(text), 0, 0)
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

fn wide_fence_widths(text: &[u16], runs: &[(usize, usize)]) -> Vec<usize> {
    let language = |&u: &u16| u8::try_from(u).is_ok_and(|b| b.is_ascii_alphanumeric() || b"+#-._".contains(&b));
    let mut widths = Vec::new();
    for &(start, end) in runs {
        let width = end - start;
        if width >= 4 && text[end..].iter().find(|&u| !language(u)) == Some(&10) {
            widths.push(width);
        }
    }
    widths.sort_unstable();
    widths.dedup();
    widths
}

fn fence_signature(matches: &[Match], len: usize, last: usize) -> Vec<(usize, usize, bool)> {
    matches.iter().map(|m| (m.full.start, m.full.end.min(len + 1), m.body.contains(&last))).collect()
}

fn ends_in_pre_closing(text: &[u16], last: usize, closing_end: usize, fences: Vec<Match>) -> bool {
    let mut s = Scanner { text, inline: [0; 5], fences: None, cursor: 0 };
    let mut pre = Some(fences);
    while let Some(found) = s.find_match_with(Some((closing_end, &mut pre))) {
        if found.kind == Kind::Pre && found.body.contains(&last) {
            return true;
        }
        s.cursor = found.full.end + usize::from(s.text.get(found.full.end).is_some_and(|&u| trailing(u)));
    }
    false
}

pub fn ends_in_code(mut text: Vec<u16>) -> bool {
    let len = text.len();
    let Some(last) = len.checked_sub(1) else { return false };
    if !text.contains(&TICK) {
        return false;
    }
    let last_line_start = text.iter().rposition(|&u| u == 10).map_or(0, |p| p + 1);
    if text[last_line_start..].contains(&TICK) {
        text.push(TICK);
        if scanner(&text).any(|m| matches!(m.kind, Kind::Code | Kind::Pre) && m.body.contains(&last)) {
            return true;
        }
        text.truncate(len);
    }
    let runs = collect_fence_runs(&text);
    if runs.is_empty() {
        return false;
    }
    let fence_end = runs[0].1;
    let scan_end = text[fence_end..].iter().position(|&u| u == 10).map_or(len, |p| fence_end + p);
    let mut seen: Vec<Vec<(usize, usize, bool)>> = Vec::new();
    for width in std::iter::once(3).chain(wide_fence_widths(&text, &runs)) {
        let closing_end = len + 1 + width;
        let candidates = fences_from_runs(&runs, closing_end, width);
        if !candidates.iter().any(|m| m.body.contains(&last)) {
            continue;
        }
        let sig = fence_signature(&candidates, len, last);
        if seen.contains(&sig) {
            continue;
        }
        if ends_in_pre_closing(&text[..scan_end], last, closing_end, candidates) {
            return true;
        }
        seen.push(sig);
    }
    false
}

impl Iterator for Scanner<'_> {
    type Item = Match;

    fn next(&mut self) -> Option<Match> {
        let found = self.find_match_with(None)?;
        self.cursor = found.full.end + usize::from(self.text.get(found.full.end).is_some_and(|&u| trailing(u)));
        Some(found)
    }
}

impl Scanner<'_> {
    #[inline(never)]
    fn fence(&mut self, start: usize, closing: Option<(usize, &mut Option<Vec<Match>>)>) -> Option<Match> {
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
            if let Some((closing_end, _)) = closing {
                return Some(Match { full: start..closing_end, body: start + 3..closing_end - 3, kind: Kind::Pre });
            }
            return None;
        }
        let fences = match closing {
            Some((_, pre)) => self.fences.get_or_insert_with(|| pre.take().unwrap_or_default()),
            None => self.fences.get_or_insert_with(|| fences(text)),
        };
        while fences.last().is_some_and(|m| m.full.start < start) {
            fences.pop();
        }
        if fences.last().is_some_and(|m| m.full.start == start) { fences.pop() } else { None }
    }

    fn find_match_with(&mut self, mut closing: Option<(usize, &mut Option<Vec<Match>>)>) -> Option<Match> {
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
                    && text[cursor..i].iter().rfind(|&&u| !invisible(u)).is_none_or(|&u| space(u) || before_code(u)));
            if unit == TICK
                && (i == cursor || text[i - 1] != TICK)
                && text.get(i + 1..i + 3) == Some(&[TICK, TICK])
                && let Some(found) = self.fence(i, closing.as_mut().map(|(e, p)| (*e, &mut **p)))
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
                            .find(|&&u| unit != TICK || !invisible(u))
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
