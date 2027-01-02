use crate::{Kind, Mark, whitespace};
use std::borrow::Cow;
use std::ops::Range;
use telegram_draft_marks::{Match, scan};

pub(super) fn accepts(found: &Match, groups: &[&[Mark]]) -> bool {
    let start = found.full.start as isize;
    let end = found.full.end as isize;
    for group in groups {
        let first = group.partition_point(|m| m.end <= start);
        let past = group.partition_point(|m| m.start < end);
        if first == past {
            continue;
        }
        let left = group[first].start;
        let right = group[past - 1].end;
        let allowed = match (group[first].kind, found.kind) {
            (Kind::Quote, _) => past == first + 1 && left <= start && right >= end,
            (Kind::Pre, Kind::Pre) => left >= found.body.start as isize && right <= end,
            (Kind::Pre, _) => false,
            (Kind::AnalyticsExcluded, Kind::Spoiler) => true,
            (_, Kind::Pre | Kind::Code) => {
                left >= found.body.start as isize && right <= found.body.end as isize
            }
            _ => false,
        };
        if !allowed {
            return false;
        }
    }
    true
}

pub fn can_name_a_language(name: &str) -> bool {
    name.chars().all(|c| match c as u32 {
        0..=127 => c.is_ascii_alphanumeric() || "+#-._".contains(c),
        0x200c
        | 0x200d
        | 0x20e3
        | 0x24b6..=0x24e9
        | 0x1f130..=0x1f189
        | 0x1f3fb..=0x1f3ff
        | 0xe0020..=0xe007f => false,
        _ => c.is_alphanumeric() || telegram_characters::joins_the_last(c),
    })
}

fn language(found: &mut Match, text: &[u16]) -> String {
    let mut language = String::new();
    let body = &text[found.body.clone()];
    if let Some(n) = body.iter().position(|&u| u == 10)
        && n + 1 < body.len()
    {
        let blank = |unit: &&u16| matches!(**unit, 9 | 13 | 32);
        let header = &body[..n - body[..n].iter().rev().take_while(blank).count()];
        if header.is_empty() {
            found.body.start += n + 1;
            return language;
        }
        if body[n + 1..].iter().all(|&u| whitespace(u)) {
            return language;
        }
        let name = String::from_utf16_lossy(header);
        if can_name_a_language(&name) {
            language = name;
            found.body.start += n + 1;
        }
    }
    language
}

fn write_styled(
    text: &[u16],
    body: Range<usize>,
    outer: &[Kind],
    first: usize,
    output: &mut Vec<u16>,
    marks: &mut Vec<Mark>,
) {
    let mut copied = body.start;
    for mut found in scan(&text[body.clone()]) {
        for range in [&mut found.full, &mut found.body] {
            *range = body.start + range.start..body.start + range.end;
        }
        if outer.contains(&found.kind) || matches!(found.kind, Kind::Code | Kind::Pre) {
            continue;
        }
        output.extend_from_slice(&text[copied..found.full.start]);
        copied = found.full.end;
        let start = (output.len() - first) as isize;
        let outer = [outer, &[found.kind]].concat();
        write_styled(text, found.body, &outer, first, output, marks);
        marks.push(Mark {
            start,
            end: (output.len() - first) as isize,
            payload: 0,
            kind: found.kind,
        });
    }
    output.extend_from_slice(&text[copied..body.end]);
}

pub(super) fn apply(
    text: &[u16],
    local: &[Mark],
    output: &mut Vec<u16>,
    languages: &mut Vec<Cow<str>>,
    marks: &mut Vec<Mark>,
) {
    let first = output.len();
    let mut copied = 0;
    let mut edits = Vec::new();
    let groups: Vec<_> = local.chunk_by(|a, b| a.kind == b.kind).collect();
    for mut found in scan(text) {
        if !accepts(&found, &groups) {
            continue;
        }
        let payload = if found.kind == Kind::Pre {
            languages.push(language(&mut found, text).into());
            languages.len() - 1
        } else {
            0
        };
        output.extend_from_slice(&text[copied..found.full.start]);
        copied = found.full.end;
        let start = output.len() - first;
        if matches!(found.kind, Kind::Code | Kind::Pre) {
            output.extend_from_slice(&text[found.body]);
        } else {
            write_styled(text, found.body, &[found.kind], first, output, marks);
        }
        let end = output.len() - first;
        marks.push(Mark {
            start: start as isize,
            end: end as isize,
            payload,
            kind: found.kind,
        });
        if !local.is_empty() {
            edits.push((
                found.full.start as isize..found.full.end as isize,
                (copied - end) as isize,
            ));
        }
    }
    output.extend_from_slice(&text[copied..]);
    let shift = |at| {
        let count = edits.partition_point(|(range, _)| range.end <= at);
        if count == 0 { 0 } else { edits[count - 1].1 }
    };
    for mark in local {
        let i = edits.partition_point(|(range, _)| range.end <= mark.start);
        if edits
            .get(i)
            .is_some_and(|(r, _)| r.start < mark.start && mark.end <= r.end)
        {
            continue;
        }
        marks.push(Mark {
            start: mark.start - shift(mark.start),
            end: mark.end - shift(mark.end),
            ..*mark
        });
    }
}
