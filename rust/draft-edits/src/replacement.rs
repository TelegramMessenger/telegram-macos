use super::{Draft, Kind, Mark, marks, utf16_len};
use std::ops::Range;

pub enum Replacement<'a> {
    Selection(&'a [Mark]),
    Characters,
    Insertion(&'a [Mark]),
    Inheriting { marks: &'a [Mark], at: isize, allowed: &'a [bool] },
}

fn insert_inherits(mark: Mark, range: &Range<isize>, starts: u16) -> bool {
    match mark.kind {
        Kind::Animated => false,
        Kind::Mention | Kind::Url | Kind::Date => {
            range.start > mark.start
                && range.start < mark.end
                && range.end <= mark.end
                && starts & (1 << mark.kind as u8) == 0
        }
        _ => true,
    }
}

fn splice(text: &str, len: usize, cut: Range<usize>, fragment: &str) -> String {
    if len == text.len() {
        return [&text[..cut.start], fragment, &text[cut.end..]].concat();
    }
    let mut chars = text.char_indices();
    let mut advance = |mut count: usize| {
        while count > 0 {
            count = count.checked_sub(chars.next()?.1.len_utf16())?;
        }
        Some(chars.offset())
    };
    if let Some(start) = advance(cut.start)
        && let Some(end) = advance(cut.len())
    {
        return [&text[..start], fragment, &text[end..]].concat();
    }
    let mut units: Vec<_> = text.encode_utf16().collect();
    units.splice(cut, fragment.encode_utf16());
    String::from_utf16_lossy(&units)
}

pub fn replace_selection(
    text: &str,
    marks: &[Mark],
    range: Range<isize>,
    fragment: &str,
    replacement: Replacement<'_>,
) -> Draft {
    let len = if text.is_ascii() { text.len() } else { utf16_len(text) };
    let start = range.start.clamp(0, len as isize);
    let end = range.end.clamp(start, len as isize);
    let text = splice(text, len, start as usize..end as usize, fragment);
    let inserted = utf16_len(fragment);
    let caret = start + inserted as isize;
    let delta = caret - end;
    let mut starts = 0u16;
    let (incoming, source) = match replacement {
        Replacement::Selection(marks) => (marks, None),
        Replacement::Characters => (&[][..], Some(if start == end && start > 0 { start - 1 } else { start })),
        Replacement::Insertion(marks) => {
            let mut inherit = range.start > 0;
            for m in marks {
                if m.start.max(0) >= m.end.min(inserted as isize) {
                    continue;
                }
                if !matches!(m.kind, Kind::Animated | Kind::Mention | Kind::Url | Kind::Date) {
                    inherit = false;
                    break;
                }
                if m.start <= 0 {
                    starts |= 1 << m.kind as u8;
                }
            }
            (marks, inherit.then(|| range.start - 1))
        }
        Replacement::Inheriting { marks, at, .. } => (marks, Some(at)),
    };
    let mut moved = Vec::with_capacity(marks.len() + incoming.len());
    for (index, mut mark) in marks.iter().copied().enumerate() {
        if !mark.clip(&(0..len)) {
            continue;
        }
        let inherits = inserted != 0
            && source.is_some_and(|at| mark.start <= at && at < mark.end)
            && match replacement {
                Replacement::Insertion(_) => insert_inherits(mark, &range, starts),
                Replacement::Inheriting { allowed, .. } => allowed.get(index) == Some(&true),
                _ => true,
            };
        if inherits {
            mark.start = mark.start.min(start);
            mark.end = mark.end.max(end) + delta;
            moved.push(mark);
        } else if mark.end <= start {
            moved.push(mark);
        } else if mark.start >= end {
            moved.push(Mark { start: mark.start + delta, end: mark.end + delta, ..mark });
        } else if mark.start < start && mark.end > end && inserted == 0 {
            moved.push(Mark { end: mark.end + delta, ..mark });
        } else {
            if mark.start < start {
                moved.push(Mark { end: start, ..mark });
            }
            if mark.end > end {
                moved.push(Mark { start: caret, end: mark.end + delta, ..mark });
            }
        }
    }
    for mut mark in incoming.iter().copied() {
        if mark.clip(&(0..inserted)) {
            moved.push(Mark { start: start + mark.start, end: start + mark.end, ..mark });
        }
    }
    let marks = marks::normalize(&moved, (len as isize + delta) as usize, marks::Priority::Input, |a, b| a == b);
    Draft { text, marks, selection: caret as usize..caret as usize }
}
