#![forbid(unsafe_code)]

pub mod refresh;

use std::ops::Range;
pub use telegram_draft_marks::{Kind, Mark};
use telegram_draft_marks::{Priority, normalize};

pub enum Command {
    Toggle(Kind),
    Clear(Option<Kind>),
    Quote { range: Range<isize>, collapsed: bool, keep_selection: bool },
}

#[derive(Debug, Eq, PartialEq)]
pub struct Formatted {
    pub text: String,
    pub marks: Vec<Mark>,
    pub selection: Range<isize>,
}

fn covered(marks: &mut &[Mark], at: isize, end: &mut isize) -> bool {
    while marks.first().is_some_and(|m| m.end <= at) {
        *marks = &marks[1..];
    }
    let Some(mark) = marks.first() else { return false };
    let covered = mark.start <= at;
    *end = (*end).min(if covered { mark.end } else { mark.start });
    covered
}

fn line_break(units: &[u16], index: usize) -> bool {
    match units[index] {
        13 => units.get(index + 1) != Some(&10),
        10 | 0x2028 | 0x2029 => true,
        _ => false,
    }
}

fn should_remove(units: &[u16], marks: &[Mark], range: &Range<isize>, kind: Kind) -> Option<bool> {
    let group = |k| &marks[marks.partition_point(|m| m.kind < k)..marks.partition_point(|m| m.kind <= k)];
    let mut style = group(kind);
    let mut animated = group(Kind::Animated);
    let mut text = false;
    let mut emoji = None;
    let mut start = range.start;
    while start < range.end {
        let mut end = range.end;
        let styled = covered(&mut style, start, &mut end);
        if covered(&mut animated, start, &mut end) {
            emoji = Some(emoji.unwrap_or(true) && styled);
        } else if kind != Kind::Quote
            || (start as usize..end as usize).any(|i| !line_break(units, i) && !units[i..].starts_with(&[13, 10]))
        {
            if !styled {
                return Some(false);
            }
            text = true;
        }
        start = end;
    }
    if text { Some(true) } else { emoji }
}

fn add_style(marks: &mut Vec<Mark>, range: &Range<isize>, kind: Kind) {
    let first = marks.partition_point(|m| m.kind < kind || (m.kind == kind && m.end < range.start));
    let end = first + marks[first..].partition_point(|m| m.kind == kind && m.start <= range.end);
    let mut mark = Mark { kind, start: range.start, end: range.end, payload: 0 };
    if first < end {
        if marks[first].start < mark.start {
            mark.start = marks[first].start;
            mark.payload = marks[first].payload;
        }
        mark.end = mark.end.max(marks[end - 1].end);
    }
    marks.splice(first..end, [mark]);
}

fn remove(marks: &[Mark], range: &Range<isize>, kind: Option<Kind>) -> Vec<Mark> {
    let mut out = Vec::with_capacity(marks.len() + 2);
    for &m in marks {
        let matches = match kind {
            Some(k) => k == m.kind,
            None => !matches!(m.kind, Kind::Animated | Kind::AnalyticsExcluded),
        };
        if !matches || m.end <= range.start || m.start >= range.end {
            out.push(m);
        } else {
            if m.start < range.start {
                out.push(Mark { end: range.start, ..m });
            }
            if m.end > range.end {
                out.push(Mark { start: range.end, ..m });
            }
        }
    }
    out
}

fn quote(marks: &mut Vec<Mark>, range: &Range<isize>, collapsed: bool) {
    *marks = remove(marks, range, Some(Kind::Quote));
    let index = marks.partition_point(|m| (m.kind, m.start) < (Kind::Quote, range.start));
    marks.insert(index, Mark { kind: Kind::Quote, start: range.start, end: range.end, payload: collapsed as usize });
}

fn line_breaks(
    units: &mut Vec<u16>,
    marks: &mut Vec<Mark>,
    range: &Range<isize>,
    selection: &mut Range<isize>,
    removing: bool,
) {
    let crlf = |at: isize| units[at as usize..].starts_with(&[13, 10]);
    if removing && crlf(range.end) {
        marks.retain_mut(|m| {
            if m.kind == Kind::Quote && m.start == range.end {
                m.start += 2;
            }
            m.start < m.end
        });
    }
    let needs_break = |at: isize| {
        let i = at as usize;
        let inside_line = i > 0 && i < units.len() && !line_break(units, i - 1) && !line_break(units, i) && !crlf(at);
        inside_line
            && !(removing && matches!((units[i - 1], units[i]), (0xd800..=0xdbff, 0xdc00..=0xdfff)))
            && marks.iter().any(|m| m.kind == Kind::Quote && (m.start == at || m.end == at))
    };
    let before = needs_break(range.start);
    let after = needs_break(range.end);
    if !before && !after {
        return;
    }
    if after {
        units.insert(range.end as usize, 10);
    }
    if before {
        units.insert(range.start as usize, 10);
        *selection = range.start + 1..range.end + 1;
    }
    let mut out = Vec::with_capacity(marks.len() + 4);
    for mut m in marks.iter().copied() {
        let mut shift = 0;
        for (insert, at) in [(before, range.start), (after, range.end)] {
            if insert && m.end > at {
                if m.start < at {
                    out.push(Mark { start: m.start + shift, end: at + shift, ..m });
                    m.start = at;
                }
                shift += 1;
            }
        }
        m.start += shift;
        m.end += shift;
        out.push(m);
    }
    *marks = out;
}

pub fn format(text: &str, marks: &[Mark], mut selection: Range<isize>, command: Command) -> Formatted {
    let mut units = Vec::new();
    let len = match command {
        Command::Toggle(Kind::Quote) => {
            units.reserve(text.len() + 2);
            units.extend(text.encode_utf16());
            units.len()
        }
        _ if text.is_ascii() => text.len(),
        _ => text.chars().count() + text.bytes().filter(|&byte| byte >= 0xf0).count(),
    };
    let mut marks = normalize(marks, len, Priority::Input, |a, b| a == b);
    let target = match &command {
        Command::Quote { range, keep_selection, .. } => {
            if !keep_selection && !range.is_empty() {
                selection = range.clone();
            }
            range
        }
        _ => &selection,
    };
    let range = target.start.max(0)..target.end.min(len as isize);
    if !range.is_empty() {
        match command {
            Command::Clear(Some(Kind::Animated | Kind::AnalyticsExcluded))
            | Command::Toggle(Kind::Animated | Kind::AnalyticsExcluded) => {}
            Command::Clear(kind) => {
                let splits_quote = matches!(kind, None | Some(Kind::Quote))
                    && marks.iter().any(|m| {
                        m.kind == Kind::Quote
                            && m.start < range.end
                            && range.start < m.end
                            && (m.start < range.start || range.end < m.end)
                    });
                marks = remove(&marks, &range, kind);
                if splits_quote {
                    units.reserve(len + 2);
                    units.extend(text.encode_utf16());
                    line_breaks(&mut units, &mut marks, &range, &mut selection, true);
                }
            }
            Command::Toggle(kind) => match should_remove(&units, &marks, &range, kind) {
                Some(true) => {
                    marks = remove(&marks, &range, Some(kind));
                    if kind == Kind::Quote {
                        line_breaks(&mut units, &mut marks, &range, &mut selection, true);
                    }
                }
                Some(false) if kind == Kind::Quote => {
                    quote(&mut marks, &range, false);
                    line_breaks(&mut units, &mut marks, &range, &mut selection, false);
                }
                Some(false) if kind == Kind::Code => {
                    marks.push(Mark { kind, start: range.start, end: range.end, payload: 0 });
                    marks = normalize(&marks, len, Priority::Input, |a, b| a == b);
                }
                Some(false)
                    if matches!(kind, Kind::Bold | Kind::Italic | Kind::Strike | Kind::Underline | Kind::Spoiler) =>
                {
                    add_style(&mut marks, &range, kind);
                }
                _ => {}
            },
            Command::Quote { collapsed, .. } => quote(&mut marks, &range, collapsed),
        }
    }
    Formatted {
        text: if units.len() > len { String::from_utf16_lossy(&units) } else { text.to_owned() },
        marks,
        selection,
    }
}
