#![forbid(unsafe_code)]

use telegram_draft_marks as marks;
mod replacement;
mod shortcuts;

pub use marks::{Kind, Mark};
pub use replacement::{Replacement, replace_selection};
pub use shortcuts::{Shortcuts, expand_shortcuts, literal_ranges, typing_in_code};
use std::ops::Range;
use telegram_characters::cluster_end;

#[derive(Debug, Eq, PartialEq)]
pub struct Draft {
    pub text: String,
    pub marks: Vec<Mark>,
    pub selection: Range<usize>,
}

struct Edit {
    start: isize,
    end: isize,
    before: isize,
    after: isize,
    block: Option<Mark>,
}

#[derive(Default)]
struct Edits {
    units: Vec<u16>,
    changes: Vec<Edit>,
}

impl Edits {
    fn push(
        &mut self,
        source: &[u16],
        range: Range<usize>,
        replacement: impl IntoIterator<Item = u16>,
        block: Option<Mark>,
    ) {
        let cursor = self.changes.last().map_or(0, |e| e.end as usize);
        self.units.extend_from_slice(&source[cursor..range.start]);
        let before = self.units.len() as isize;
        self.units.extend(replacement);
        self.changes.push(Edit {
            start: range.start as isize,
            end: range.end as isize,
            before,
            after: self.units.len() as isize,
            block,
        });
    }

    fn finish(mut self, source: &[u16], marks: Vec<Mark>, fences: bool) -> Draft {
        let cursor = self.changes.last().map_or(0, |e| e.end as usize);
        self.units.extend_from_slice(&source[cursor..]);
        let length = self.units.len();
        let mut moved = Vec::with_capacity(marks.len());
        for mark in marks {
            if fences && mark.kind == Kind::Pre {
                continue;
            }
            let first = self.changes.partition_point(|e| e.end < mark.start);
            let mut delta = if first == 0 {
                0
            } else {
                let prior = &self.changes[first - 1];
                prior.after - prior.end
            };
            let mut start = mark.start + delta;
            for edit in &self.changes[first..] {
                if edit.start > mark.end || (edit.start == mark.end && edit.block.is_none()) {
                    break;
                }
                if let Some(block) = edit.block {
                    let inherits = mark.kind == Kind::Quote && mark.start <= block.start && mark.end >= block.end;
                    if !inherits {
                        if edit.start == mark.end {
                            break;
                        }
                        if start < edit.before {
                            moved.push(Mark { start, end: edit.before, ..mark });
                        }
                        start = edit.after;
                    }
                } else if mark.start > edit.start {
                    start = edit.after;
                }
                delta = edit.after - edit.end.min(mark.end);
                if edit.end > mark.end {
                    break;
                }
            }
            let end = mark.end + delta;
            if start < end {
                marks::append(&mut moved, Mark { start, end, ..mark }, |a, b| a == b);
            }
        }
        Draft {
            text: String::from_utf16_lossy(&self.units),
            marks: moved,
            selection: if fences { length..length } else { 0..length },
        }
    }
}

fn utf16_len(text: &str) -> usize {
    let units = |byte: u8| u8::from(byte & 0xc0 != 0x80) + u8::from(byte >= 0xf0);
    let chunks = text.as_bytes().chunks(128);
    chunks.map(|chunk| usize::from(chunk.iter().fold(0, |sum, &byte| sum + units(byte)))).sum()
}

fn without_blocks(text: &str, marks: &[Mark]) -> Draft {
    let length = utf16_len(text);
    let marks = marks::normalize(marks, length, marks::Priority::Input, |a, b| a == b);
    let mut kept = Vec::with_capacity(marks.len());
    for mark in marks.into_iter().filter(|mark| mark.start < mark.end) {
        marks::append(&mut kept, mark, |a, b| a == b);
    }
    Draft { text: text.to_owned(), marks: kept, selection: length..length }
}

pub fn fence_blocks(text: &str, marks: &[Mark], languages: &[&str]) -> Draft {
    if marks.iter().all(|mark| mark.kind != Kind::Pre) {
        return without_blocks(text, marks);
    }
    let source: Vec<_> = text.encode_utf16().collect();
    let marks = marks::normalize(marks, source.len(), marks::Priority::Input, |a, b| a == b);
    let mut edits = Edits::default();
    for &block in marks.iter().filter(|m| m.kind == Kind::Pre) {
        let start = block.start as usize;
        let end = block.end as usize;
        let code = &source[start..end];
        let language = languages.get(block.payload).copied().unwrap_or_default();
        let mut width = 3;
        let mut run = 0;
        let mut newline = !language.is_empty();
        for &unit in code {
            run = if unit == 96 { run + 1 } else { 0 };
            width = width.max(run + 1);
            newline |= matches!(unit, 10 | 0x2028);
        }
        if !newline && code.first() == Some(&96) {
            newline = cluster_end(&String::from_utf16_lossy(code), 0) == 1;
        }
        let ticks = std::iter::repeat_n(96, width);
        let opening = ticks.clone().chain(language.encode_utf16()).chain(newline.then_some(10));
        edits.push(&source, start..start, opening, Some(block));
        edits.push(&source, end..end, ticks, Some(block));
    }
    edits.finish(&source, marks, true)
}
