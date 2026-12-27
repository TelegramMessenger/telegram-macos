#![forbid(unsafe_code)]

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

fn links(
    source: &[u16],
    cuts: &[usize],
    marks: &[Mark],
    urls: &[&str],
    out: &mut Vec<Span>,
) -> Option<()> {
    let mut events = Vec::new();
    for (i, m) in marks.iter().enumerate() {
        if m.kind == Kind::Link && m.range.end <= source.len() && m.range.start < m.range.end {
            urls.get(m.payload)?;
            events.push((m.range.start, i, true));
            events.push((m.range.end, i, false));
        }
    }
    if events.is_empty() {
        return Some(());
    }
    events.sort_unstable();
    let mut events = events.into_iter().peekable();
    let keys: Vec<_> = urls.iter().map(|url| canonical(url)).collect();
    let mut active = BTreeMap::<&str, BTreeSet<usize>>::new();
    let mut latest = BTreeSet::new();
    for pair in cuts.windows(2) {
        while let Some((_, i, start)) = events.next_if(|e| e.0 <= pair[0]) {
            let group = active.entry(&keys[marks[i].payload]).or_default();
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
        if latest.is_empty() {
            continue;
        }
        let shown = String::from_utf16_lossy(&source[range.clone()]);
        let key = canonical(&shown);
        for &i in latest.iter().rev() {
            let payload = marks[i].payload;
            if keys[payload] != key {
                out.push(Span {
                    start: range.start as isize,
                    end: range.end as isize,
                    kind: Style::Url,
                    payload,
                });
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
    let mut cuts = vec![start, end];
    let mut styles = Vec::new();
    let mut emojis = Vec::new();
    for m in marks {
        let block = matches!(m.kind, Pre | Quote);
        if !block {
            for at in [m.range.start, m.range.end] {
                if start < at && at < end {
                    cuts.push(at);
                }
            }
        }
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
    cuts.sort_unstable();
    cuts.dedup();
    let mut edits = Vec::new();
    for m in &emojis {
        if cuts.get(cuts.partition_point(|&p| p <= m.range.start)) != Some(&m.range.end) {
            return None;
        }
        if m.kind == Replacement {
            edits.push((m.range.clone(), *replacements.get(m.payload)?, 0usize));
        }
    }
    links(source, &cuts, marks, urls, &mut styles)?;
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
    let moved = |p: usize| {
        let n = edits.partition_point(|e| e.0.end <= p);
        if n == 0 {
            Some(p - start)
        } else {
            let (r, _, after) = &edits[n - 1];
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
