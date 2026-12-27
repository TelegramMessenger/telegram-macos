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

fn covered(marks: &mut &[Mark], at: isize) -> bool {
    while marks.first().is_some_and(|m| m.end <= at) {
        *marks = &marks[1..];
    }
    marks.first().is_some_and(|m| m.start <= at)
}

fn should_remove(units: &[u16], marks: &[Mark], range: &Range<isize>, kind: Kind) -> Option<bool> {
    let group = |k| &marks[marks.partition_point(|m| m.kind < k)..marks.partition_point(|m| m.kind <= k)];
    let mut style = group(kind);
    let mut animated = group(Kind::Animated);
    let mut text = false;
    let mut emoji = None;
    for i in range.clone() {
        let styled = covered(&mut style, i);
        if covered(&mut animated, i) {
            emoji = Some(emoji.unwrap_or(true) && styled);
        } else if kind != Kind::Quote || units[i as usize] != 10 {
            if !styled {
                return Some(false);
            }
            text = true;
        }
    }
    if text { Some(true) } else { emoji }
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

fn line_breaks(units: &mut Vec<u16>, marks: &mut Vec<Mark>, range: &Range<isize>, selection: &mut Range<isize>) {
    let needs_break = |i: usize| i > 0 && i < units.len() && units[i - 1] != 10 && units[i] != 10;
    let before = needs_break(range.start as usize);
    let after = needs_break(range.end as usize);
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
    let mut units: Vec<_> = text.encode_utf16().collect();
    let len = units.len();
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
            Command::Clear(kind) => marks = remove(&marks, &range, kind),
            Command::Toggle(kind) => match should_remove(&units, &marks, &range, kind) {
                Some(true) => marks = remove(&marks, &range, Some(kind)),
                Some(false) if kind == Kind::Quote => {
                    quote(&mut marks, &range, false);
                    line_breaks(&mut units, &mut marks, &range, &mut selection);
                }
                Some(false)
                    if matches!(
                        kind,
                        Kind::Bold | Kind::Italic | Kind::Code | Kind::Strike | Kind::Underline | Kind::Spoiler
                    ) =>
                {
                    marks.push(Mark { kind, start: range.start, end: range.end, payload: 0 });
                    marks = normalize(&marks, len, Priority::Input, |a, b| a == b);
                }
                _ => {}
            },
            Command::Quote { collapsed, .. } => quote(&mut marks, &range, collapsed),
        }
    }
    Formatted {
        text: if units.len() == len { text.to_owned() } else { String::from_utf16_lossy(&units) },
        marks,
        selection,
    }
}
