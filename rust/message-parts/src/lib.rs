#![forbid(unsafe_code)]

mod markdown;
use std::borrow::Cow;

use std::ops::Range;
pub use markdown::can_name_a_language;
use telegram_characters::cluster_end;
pub use telegram_draft_marks::{Kind, Mark};
use telegram_draft_marks::{Priority, normalize, scan};

#[derive(Debug, Eq, PartialEq)]
pub struct Part {
    pub source_end: usize,
    pub text: Range<usize>,
    pub marks: Range<usize>,
}

#[derive(Default, Debug, Eq, PartialEq)]
pub struct Messages<'a> {
    pub text: Vec<u16>,
    pub marks: Vec<Mark>,
    pub languages: Vec<Cow<'a, str>>,
    pub parts: Vec<Part>,
}

fn newline(unit: u16) -> bool {
    matches!(unit, 10..=13 | 0x85 | 0x2028 | 0x2029)
}

fn space(unit: u16) -> bool {
    matches!(
        unit,
        9 | 32 | 0xa0 | 0x1680 | 0x2000..=0x200b | 0x202f | 0x205f | 0x3000
    )
}

fn whitespace(unit: u16) -> bool {
    space(unit) || newline(unit)
}

#[derive(Default)]
struct Clusters {
    byte: usize,
    units: Range<usize>,
}

impl Clusters {
    fn start(&mut self, text: &str, at: usize) -> usize {
        while self.units.end <= at && self.byte < text.len() {
            let end = cluster_end(text, self.byte);
            let count = text[self.byte..end].encode_utf16().count();
            self.units = self.units.end..self.units.end + count;
            self.byte = end;
        }
        self.units.start
    }
}

fn cut(
    text: &str,
    units: &[u16],
    start: usize,
    limit: usize,
    indent: usize,
    clusters: &mut Clusters,
) -> usize {
    if limit == 0 || units.len() - start <= limit {
        return units.len();
    }
    let rest = &units[start..start + limit];
    let fewest = (units.len() - start - 1) % limit + 1;
    let least = fewest.min(limit / 2 + 1).max(indent + 1);
    if let Some(end) = (0..rest.len())
        .rev()
        .find_map(|i| match rest[i..] {
            [10, 10, ..] => Some(i + 2),
            [13, 10, 13, 10, ..] => Some(i + 4),
            _ => None,
        })
        .filter(|&end| end >= least)
    {
        return start + end;
    }
    let late = |i: &usize| i + 1 >= least;
    if let Some(i) = rest
        .iter()
        .rposition(|&u| newline(u))
        .filter(late)
        .or_else(|| rest.iter().rposition(|&u| space(u)).filter(late))
    {
        return start + i + 1;
    }
    let end = start + limit;
    if units[end - 1] < 128 && units[end] < 128 {
        return end;
    }
    let boundary = clusters.start(text, end);
    if boundary > start { boundary } else { end }
}

fn trim(units: &[u16]) -> Range<usize> {
    let start = units
        .iter()
        .position(|&u| !whitespace(u))
        .unwrap_or(units.len());
    let end = units
        .iter()
        .rposition(|&u| !whitespace(u))
        .map_or(start, |i| i + 1);
    start..end
}

fn fragment(units: &mut [u16], mut styled: bool) -> Range<usize> {
    if let Some(first @ 0xdc00..=0xdfff) = units.first_mut() {
        *first = 0xfffd;
    }
    if let Some(last @ 0xd800..=0xdbff) = units.last_mut() {
        *last = 0xfffd;
    }
    let original = trim(units);
    for u in &mut units[original] {
        if matches!(*u, 0x2028 | 0xfffc) {
            *u = 10;
            styled = true;
        }
    }
    let mut range = trim(units);
    if !range.is_empty() && units[range.end - 1] >= 128 {
        let text = String::from_utf16_lossy(&units[range.clone()]);
        let mut end = range.end;
        for c in text.chars().rev() {
            end -= c.len_utf16();
            if whitespace(units[end]) {
                if !styled && (c.is_control() || matches!(units[end], 0x200b | 0x2028 | 0x2029)) {
                    break;
                }
                styled = true;
                range.end = end;
            } else if !telegram_characters::joins_the_last(c) {
                break;
            }
        }
    }
    range
}

fn is_code(mark: &Mark) -> bool {
    matches!(mark.kind, Kind::Pre | Kind::Code)
}

fn same_language(languages: &[Cow<str>], a: usize, b: usize) -> bool {
    let name = |i: usize| languages.get(i).map_or("", Cow::as_ref);
    a == b || telegram_characters::is_same(name(a), name(b))
}

fn may_format(text: &[u8]) -> bool {
    text.windows(2).fold(false, |found, pair| {
        found
            | (pair[0] == b'`')
            | ((pair[0] == pair[1]) & matches!(pair[0], b'*' | b'_' | b'|' | b'~'))
    })
}

pub fn split<'a>(draft: &str, marks: &[Mark], languages: &[&'a str], limit: usize) -> Messages<'a> {
    split_parts(draft, None, marks, languages, limit).unwrap_or_default()
}

pub fn split_range<'a>(
    draft: &str,
    range: Range<usize>,
    marks: &[Mark],
    languages: &[&'a str],
) -> Option<Messages<'a>> {
    split_parts(draft, Some(range), marks, languages, 0)
}

fn split_parts<'a>(
    draft: &str,
    slice: Option<Range<usize>>,
    marks: &[Mark],
    languages: &[&'a str],
    limit: usize,
) -> Option<Messages<'a>> {
    let ascii = draft.is_ascii();
    if let Some(ref r) = slice
        && ascii
        && (r.start > r.end || r.end > draft.len())
    {
        return None;
    }
    let mut units: Vec<_> = if ascii {
        draft.bytes().map(u16::from).collect()
    } else {
        draft.encode_utf16().collect()
    };
    if let Some(ref r) = slice
        && (r.start > r.end || r.end > units.len())
    {
        return None;
    }
    let mut messages = Messages {
        languages: languages.iter().copied().map(Cow::Borrowed).collect(),
        ..Messages::default()
    };
    let mut normalized = normalize(marks, units.len(), Priority::Start, |a, b| {
        same_language(&messages.languages, a, b)
    });
    for mark in &mut normalized {
        if mark.kind == Kind::Pre && mark.payload >= languages.len() {
            if messages.languages.len() == languages.len() {
                messages.languages.push(Cow::Borrowed(""));
            }
            mark.payload = languages.len();
        }
    }
    let mut groups: Vec<_> = normalized.chunk_by(|a, b| a.kind == b.kind).collect();
    let mut protected = Vec::new();
    if limit != 0
        && units.len() > limit
        && units.len() <= telegram_draft_marks::LIMIT
        && (draft.contains('`') || draft.contains("||"))
    {
        let mut matches = scan(&units).peekable();
        while let Some(found) = matches.next() {
            if found.full.len() > limit
                || !matches!(found.kind, Kind::Pre | Kind::Code | Kind::Spoiler)
                || (found.kind == Kind::Code
                    && units[..found.full.start].last().is_none_or(|&unit| whitespace(unit))
                    && !units[found.body.clone()].iter().any(|&unit| space(unit)))
                || !markdown::accepts(&found, &groups)
            {
                continue;
            }
            let mut span = found.full;
            if found.kind == Kind::Pre {
                if units[found.body].last().is_some_and(|&unit| newline(unit))
                    && !units[span.end..]
                        .iter()
                        .take_while(|&&unit| !newline(unit))
                        .all(|&unit| space(unit))
                {
                    continue;
                }
            } else {
                if !ascii
                    && units[found.body]
                        .iter()
                        .any(|&u| matches!(u, 0x2028 | 0xfffc))
                {
                    continue;
                }
                if units.get(span.end).is_some_and(|&u| !whitespace(u))
                    && matches
                        .peek()
                        .is_some_and(|next| next.full.start == span.end + 1)
                {
                    span.end += 1;
                }
            }
            protected.push((span, found.kind));
        }
    }
    let mut clusters = Clusters::default();
    let mut indent = 0;
    let mut start = slice.as_ref().map_or(0, |r| r.start);
    let mut local = Vec::new();
    let mut formatted = Vec::new();
    loop {
        let mut end = match &slice {
            Some(r) => r.end,
            None => cut(draft, &units, start, limit, indent, &mut clusters),
        };
        indent = 0;
        let next_code = |at: usize| {
            groups
                .iter()
                .filter(|group| group.first().is_some_and(is_code))
                .filter_map(|group| group.get(group.partition_point(|m| m.end <= at as isize)))
                .min_by_key(|m| m.start)
        };
        let at = protected.partition_point(|(span, _)| span.end <= end);
        if let Some((span, kind)) = protected.get(at)
            && (start..end).contains(&span.start)
        {
            if span.end - start <= limit || units[start..span.start].iter().all(|&u| whitespace(u))
            {
                end = span.end;
                if matches!(kind, Kind::Spoiler | Kind::Code)
                    && units.get(end).is_some_and(|&unit| whitespace(unit))
                {
                    let content = end
                        + units[end..]
                            .iter()
                            .take_while(|&&unit| whitespace(unit))
                            .count();
                    end =
                        next_code(content).map_or(content, |m| (m.start as usize).clamp(end, content));
                    indent = content - end;
                }
            } else {
                end = span.start;
            }
        }
        let retained = if ascii {
            trim(&units[start..end])
        } else {
            fragment(&mut units[start..end], !marks.is_empty())
        };
        let mut range = start + retained.start..start + retained.end;
        if retained.start != 0
            && !range.is_empty()
            && let Some(mark) = next_code(range.start)
            && mark.start < range.start as isize
        {
            let indent = start.max(mark.start as usize);
            range.start = units[indent..range.start]
                .iter()
                .rposition(|&unit| !space(unit))
                .map_or(indent, |at| indent + at + 1);
        }
        let mut excluded = false;
        local.clear();
        for group in &mut groups {
            while group.first().is_some_and(|m| m.end <= range.start as isize) {
                *group = &group[1..];
            }
            for mark in *group {
                if mark.start >= range.end as isize {
                    break;
                }
                let mut mark = *mark;
                if mark.clip(&range) {
                    if mark.kind == Kind::AnalyticsExcluded {
                        excluded = true;
                    } else {
                        local.push(mark);
                    }
                }
            }
        }
        let text_start = messages.text.len();
        let mark_start = messages.marks.len();
        formatted.clear();
        if ascii && local.is_empty() && !may_format(&draft.as_bytes()[range.clone()]) {
            messages.text.extend_from_slice(&units[range]);
        } else {
            markdown::apply(
                &units[range],
                &local,
                &mut messages.text,
                &mut messages.languages,
                &mut formatted,
            );
        }
        let applied = &messages.text[text_start..];
        let mut keep = trim(applied);
        if !keep.is_empty()
            && let Some(code) = formatted
                .iter()
                .filter(|m| is_code(m) && (m.start..m.end).contains(&(keep.start as isize)))
                .map(|m| m.start as usize)
                .min()
        {
            keep.start = applied[code..keep.start]
                .iter()
                .rposition(|&u| newline(u))
                .map_or(code, |i| code + i + 1);
        }
        if let Some(i) = applied[keep.end..]
            .windows(2)
            .rposition(|pair| pair == [13, 10])
        {
            keep.end += i + 2;
        }
        if keep.start > 0 || text_start + keep.end < messages.text.len() {
            messages
                .text
                .copy_within(text_start + keep.start..text_start + keep.end, text_start);
            messages.text.truncate(text_start + keep.len());
            formatted.retain_mut(|m| m.clip(&keep));
        }
        formatted.sort_by_key(|m| (m.kind, m.start));
        formatted.dedup_by(|next, previous| {
            previous.merge(next, |a, b| same_language(&messages.languages, a, b))
        });
        messages.marks.append(&mut formatted);
        if excluded && !keep.is_empty() {
            messages.marks.push(Mark {
                kind: Kind::AnalyticsExcluded,
                start: 0,
                end: keep.len() as isize,
                payload: 0,
            });
        }
        messages.parts.push(Part {
            source_end: end,
            text: text_start..messages.text.len(),
            marks: mark_start..messages.marks.len(),
        });
        if slice.is_some() || end == units.len() {
            return Some(messages);
        }
        start = end;
    }
}
