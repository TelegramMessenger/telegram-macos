#![forbid(unsafe_code)]

use std::cell::OnceCell;
use std::collections::{BTreeMap, BTreeSet};
use std::ops::Range;
use telegram_characters::canonical;
use telegram_draft_marks::{Kind as Style, Mark as Span, Priority, normalize};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Kind {
    Bold,
    Italic,
    Strike,
    Underline,
    Spoiler,
    Code,
    Url,
    Mention,
    Pre,
    Quote,
    Link,
    Boundary,
    Emoji,
    Replacement,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Mark {
    pub range: Range<usize>,
    pub kind: Kind,
    pub payload: usize,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Selection {
    pub text: String,
    pub attributes: Vec<Mark>,
}

fn url_span(range: Range<usize>, payload: usize) -> Span {
    Span {
        start: range.start as isize,
        end: range.end as isize,
        kind: Style::Url,
        payload,
    }
}

fn links(
    source: &[u16],
    cuts: &[usize],
    marks: &[Mark],
    urls: &[&str],
    out: &mut Vec<Span>,
) -> Option<()> {
    let start = *cuts.first()?;
    let end = *cuts.last()?;
    let mut events = Vec::new();
    for (i, m) in marks.iter().enumerate() {
        if m.kind == Kind::Link && m.range.end <= source.len() && m.range.start < m.range.end {
            urls.get(m.payload)?;
            if m.range.start.max(start) >= m.range.end.min(end) {
                continue;
            }
            events.push((m.range.start, true, i));
            events.push((m.range.end, false, i));
        }
    }
    if events.is_empty() {
        return Some(());
    }
    events.sort_unstable();
    let keys: Vec<_> = urls.iter().map(|_| OnceCell::new()).collect();
    let key = |i: usize| keys[i].get_or_init(|| canonical(urls[i])).as_ref();
    let matches = |shown: &[u16], payload: usize| {
        if let Some(&first) = urls[payload].as_bytes().first()
            && first.is_ascii()
            && shown[0] < 128
            && u16::from(first) != shown[0]
        {
            return false;
        }
        let url = key(payload);
        if shown.iter().all(|&u| u < 128) {
            return shown.len() == url.len()
                && shown.iter().copied().eq(url.bytes().map(u16::from));
        }
        canonical(&String::from_utf16_lossy(shown)) == url
    };
    let (intervals, _) = events.as_chunks::<2>();
    if intervals.iter().all(|[open, close]| open.2 == close.2) {
        let mut pairs = cuts.windows(2).peekable();
        for [(_, _, index), _] in intervals {
            let m = &marks[*index];
            let shown = m.range.start.max(start)..m.range.end.min(end);
            if matches(&source[shown], m.payload) {
                continue;
            }
            while let Some(pair) = pairs.next_if(|p| p[0] < m.range.end) {
                if pair[0] < m.range.start {
                    continue;
                }
                let range = pair[0]..pair[1];
                if !matches(&source[range.clone()], m.payload) {
                    out.push(url_span(range, m.payload));
                }
            }
        }
        return Some(());
    }

    let shown: Vec<_> = marks.iter().map(|_| OnceCell::new()).collect();
    let mut events = events.into_iter().peekable();
    let mut active = BTreeMap::<&str, BTreeSet<usize>>::new();
    let mut latest = BTreeSet::new();
    for pair in cuts.windows(2) {
        while let Some((_, start, i)) = events.next_if(|e| e.0 <= pair[0]) {
            let group = active.entry(key(marks[i].payload)).or_default();
            if let Some(old) = group.last() {
                latest.remove(old);
            }
            if start {
                group.insert(i);
            } else {
                group.remove(&i);
            }
            if let Some(&new) = group.last() {
                latest.insert(new);
            }
        }
        let range = pair[0]..pair[1];
        for &i in latest.iter().rev() {
            let payload = marks[i].payload;
            let is_shown = *shown[i].get_or_init(|| {
                let whole = marks[i].range.start.max(start)..marks[i].range.end.min(end);
                matches(&source[whole], payload)
            });
            if !is_shown && !matches(&source[range.clone()], payload) {
                out.push(url_span(range, payload));
                break;
            }
        }
    }
    Some(())
}

const STYLES: [(Kind, Style); 10] = [
    (Kind::Bold, Style::Bold),
    (Kind::Italic, Style::Italic),
    (Kind::Strike, Style::Strike),
    (Kind::Underline, Style::Underline),
    (Kind::Spoiler, Style::Spoiler),
    (Kind::Code, Style::Code),
    (Kind::Url, Style::Url),
    (Kind::Mention, Style::Mention),
    (Kind::Pre, Style::Pre),
    (Kind::Quote, Style::Quote),
];

pub fn copy(
    source: &[u16],
    start: usize,
    fragment: &[u16],
    marks: &[Mark],
    urls: &[&str],
    replacements: &[&[u16]],
) -> Option<Selection> {
    use Kind::*;
    let end = start.checked_add(fragment.len())?;
    source.get(start..end)?;
    let mut styles = Vec::new();
    let mut emojis = Vec::new();
    let mut has_links = false;
    for m in marks {
        has_links |= m.kind == Link;
        let block = matches!(m.kind, Pre | Quote);
        let range = m.range.start.max(start)..m.range.end.min(end);
        if range.is_empty() || (block && m.range.end > source.len()) {
            continue;
        }
        match m.kind {
            Boundary | Link => (),
            Emoji | Replacement => {
                if m.range.end > source.len() {
                    continue;
                }
                if range != m.range {
                    return None;
                }
                emojis.push(m);
            }
            _ => styles.push(Span {
                start: range.start as isize,
                end: range.end as isize,
                kind: STYLES.iter().find(|pair| pair.0 == m.kind)?.1,
                payload: match m.kind {
                    Bold | Italic | Strike | Underline | Spoiler | Code => 0,
                    _ => m.payload,
                },
            }),
        }
    }
    let mut cuts = Vec::new();
    if has_links || emojis.iter().any(|m| m.range.len() > 1) {
        cuts.extend([start, end]);
        for m in marks.iter().filter(|m| !matches!(m.kind, Pre | Quote)) {
            for at in [m.range.start, m.range.end] {
                if start < at && at < end {
                    cuts.push(at);
                }
            }
        }
        cuts.sort_unstable();
        cuts.dedup();
    }
    let mut edits = Vec::new();
    for m in &emojis {
        if m.range.len() > 1
            && cuts.get(cuts.partition_point(|&p| p <= m.range.start)) != Some(&m.range.end)
        {
            return None;
        }
        if m.kind == Replacement {
            edits.push((m.range.clone(), *replacements.get(m.payload)?, 0usize));
        }
    }
    if has_links {
        links(source, &cuts, marks, urls, &mut styles)?;
    }
    let normalized = normalize(&styles, end, Priority::Input, |a, b| a == b);
    let mut attributes = Vec::with_capacity(normalized.len() + emojis.len());
    for (kind, style) in STYLES {
        attributes.extend(normalized.iter().filter(|m| m.kind == style).map(|m| Mark {
            kind,
            range: m.start as usize..m.end as usize,
            payload: m.payload,
        }));
    }
    attributes.extend(emojis.into_iter().map(|m| Mark {
        kind: Emoji,
        ..m.clone()
    }));
    let text = if edits.is_empty() {
        for m in &mut attributes {
            m.range = m.range.start - start..m.range.end - start;
        }
        String::from_utf16_lossy(fragment)
    } else {
        restore(start, fragment, edits, &mut attributes)?
    };
    Some(Selection { text, attributes })
}

fn restore(
    start: usize,
    fragment: &[u16],
    mut edits: Vec<(Range<usize>, &[u16], usize)>,
    attributes: &mut [Mark],
) -> Option<String> {
    edits.sort_by_key(|e| e.0.start);
    let mut text = Vec::with_capacity(fragment.len());
    let mut cursor = start + fragment.len();
    for (range, replacement, _) in edits.iter().rev() {
        if range.end <= cursor {
            text.extend(fragment[range.end - start..cursor - start].iter().rev());
        } else {
            text.truncate(text.len().checked_sub(range.end - cursor)?);
        }
        text.extend(replacement.iter().rev());
        cursor = range.start;
    }
    text.extend(fragment[..cursor - start].iter().rev());
    text.reverse();
    let mut size = 0usize;
    let mut removed = start;
    for (range, replacement, after) in &mut edits {
        size = size.checked_add(replacement.len())?;
        removed = removed.checked_add(range.len())?;
        *after = range.end.checked_add(size)?.checked_sub(removed)?;
    }
    let mut applied = 0;
    let mut moved = |p: usize| {
        let finished = |i: usize| edits.get(i).is_some_and(|e| e.0.end <= p);
        if finished(applied) {
            applied += 1;
        }
        if (applied > 0 && !finished(applied - 1)) || finished(applied) {
            applied = edits.partition_point(|e| e.0.end <= p);
        }
        if applied == 0 {
            Some(p - start)
        } else {
            let (r, _, after) = &edits[applied - 1];
            after.checked_add(p - r.end)
        }
    };
    for m in attributes {
        m.range = moved(m.range.start)?..moved(m.range.end)?;
        if m.range.start > m.range.end {
            return None;
        }
    }
    Some(String::from_utf16_lossy(&text))
}
