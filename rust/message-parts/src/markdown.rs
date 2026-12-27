use crate::{Kind, Mark, whitespace};
use std::ops::Range;

const TICK: u16 = 96;
const LIMIT: usize = 16_384;

fn space(u: u16) -> bool {
    u != 0x200b && whitespace(u)
}

fn trailing(u: u16) -> bool {
    space(u) || matches!(u, 46 | 44 | 58 | 63 | 33 | 59)
}

fn fences(text: &[u16]) -> Vec<(usize, usize)> {
    let mut closers = Vec::new();
    let mut run = 0;
    for (i, &unit) in text.iter().enumerate().rev() {
        if unit == TICK {
            run += 1;
            if run >= 3 {
                closers.push((run, i));
            }
        } else {
            run = 0;
        }
    }
    closers.sort_unstable();
    closers
}

struct Match {
    full: Range<usize>,
    body: Range<usize>,
    kind: Kind<'static>,
}

impl Match {
    fn accepts(&self, groups: &[&[Mark]]) -> bool {
        let start = self.full.start as isize;
        let end = self.full.end as isize;
        for group in groups {
            let first = group.partition_point(|m| m.range.end <= start);
            let past = group.partition_point(|m| m.range.start < end);
            if first == past {
                continue;
            }
            let left = group[first].range.start;
            let right = group[past - 1].range.end;
            let allowed = match (&group[first].kind, &self.kind) {
                (Kind::Quote(_), _) => past == first + 1 && left <= start && right >= end,
                (Kind::Pre(_), Kind::Pre(_)) => left >= self.body.start as isize && right <= end,
                (Kind::Pre(_), _) => false,
                (_, Kind::Pre(_) | Kind::Code) => {
                    left >= self.body.start as isize && right <= self.body.end as isize
                }
                _ => false,
            };
            if !allowed {
                return false;
            }
        }
        true
    }

    fn language(&mut self, text: &[u16]) {
        let Kind::Pre(language) = &mut self.kind else {
            return;
        };
        let body = &text[self.body.clone()];
        if let Some(n) = body.iter().position(|&u| u == 10)
            && n > 0
            && body[n..].iter().any(|&u| !whitespace(u))
        {
            let name = String::from_utf16_lossy(&body[..n]);
            if name.chars().all(|c| match c as u32 {
                0..=127 => c.is_ascii_alphanumeric() || "+#-._".contains(c),
                0x200c
                | 0x200d
                | 0x24b6..=0x24e9
                | 0x1f130..=0x1f189
                | 0x1f3fb..=0x1f3ff
                | 0xe0020..=0xe007f => false,
                _ => c.is_alphanumeric() || telegram_characters::joins_the_last(c),
            }) {
                *language = name.into();
                self.body.start += n;
            }
        }
        if self.body.len() > 1 && text[self.body.start] == 10 {
            self.body.start += 1;
        }
    }
}

struct Scanner<'a> {
    text: &'a [u16],
    inline: [usize; 5],
    fences: Option<Vec<(usize, usize)>>,
}

impl Scanner<'_> {
    fn next(&mut self, cursor: usize) -> Option<Match> {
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
            let leading = i == cursor || space(text[i - 1]);
            if unit == TICK && (i == cursor || text[i - 1] != TICK) {
                let run = text[i..].iter().take_while(|&&u| u == TICK).count();
                if run >= 3 {
                    let closers = self.fences.get_or_insert_with(|| fences(text));
                    for width in [run, 4, 3] {
                        if width > run {
                            continue;
                        }
                        let body = i + width;
                        let k = closers.partition_point(|&key| key <= (width, body));
                        if let Some(&(count, close)) = closers.get(k)
                            && count == width
                        {
                            return Some(Match {
                                full: i..close + width,
                                body: body..close,
                                kind: Kind::Pre("".into()),
                            });
                        }
                    }
                }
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
                        && text.get(*close + width).is_none_or(|&u| trailing(u))
                    {
                        break;
                    }
                    *close += 1;
                }
            }
            if *close < text.len() && text[*close] != 10 {
                return Some(Match {
                    full: i..*close + width,
                    body: body..*close,
                    kind,
                });
            }
        }
        None
    }
}

pub(super) fn apply<'a>(
    text: &[u16],
    local: &[Mark<'a>],
    output: &mut Vec<u16>,
    marks: &mut Vec<Mark<'a>>,
) {
    let mut scanner = Scanner {
        text,
        inline: [0; 5],
        fences: None,
    };
    let mut cursor = 0;
    let mut copied = 0;
    let mut removed = 0;
    let mut edits = Vec::new();
    let groups: Vec<_> = local
        .chunk_by(|a, b| a.kind.weight() == b.kind.weight())
        .collect();
    if text.len() <= LIMIT {
        while let Some(mut found) = scanner.next(cursor) {
            cursor = found.full.end;
            if text.get(cursor).is_some_and(|&u| trailing(u)) {
                cursor += 1;
            }
            if !found.accepts(&groups) {
                continue;
            }
            found.language(text);
            output.extend_from_slice(&text[copied..found.full.start]);
            output.extend_from_slice(&text[found.body.clone()]);
            copied = found.full.end;
            let start = (found.full.start - removed) as isize;
            marks.push(Mark {
                range: start..start + found.body.len() as isize,
                kind: found.kind,
            });
            removed += found.full.len() - found.body.len();
            if !local.is_empty() {
                edits.push((
                    found.full.start as isize..found.full.end as isize,
                    removed as isize,
                ));
            }
        }
    }
    output.extend_from_slice(&text[copied..]);
    let shift = |at| {
        let count = edits.partition_point(|(range, _)| range.end <= at);
        if count == 0 { 0 } else { edits[count - 1].1 }
    };
    for mark in local {
        let i = edits.partition_point(|(range, _)| range.end <= mark.range.start);
        if edits
            .get(i)
            .is_some_and(|(r, _)| r.start < mark.range.start && mark.range.end <= r.end)
        {
            continue;
        }
        let r = &mark.range;
        marks.push(Mark {
            kind: mark.kind.clone(),
            range: r.start - shift(r.start)..r.end - shift(r.end),
        });
    }
}
