#![forbid(unsafe_code)]

use telegram_draft_marks as marks;
mod replacement;
mod shortcuts;
mod undefined;

pub use marks::{Kind, Mark};
pub use replacement::{Replacement, replace_selection};
pub use shortcuts::{Shortcuts, expand_shortcuts, typing_in_code};
use std::ops::Range;
use telegram_characters::cluster_end;
use telegram_message_parts::can_name_a_language;
pub use undefined::fix_undefined_emoji;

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

fn add_fences(source: &[u16], blocks: &[Mark], languages: &[&str]) -> Edits {
    let mut edits = Edits::default();
    for &block in blocks {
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
        edits.push(source, start..start, opening, Some(block));
        edits.push(source, end..end, ticks, Some(block));
    }
    edits
}

pub fn fence_blocks(text: &str, marks: &[Mark], languages: &[&str]) -> Draft {
    if marks.iter().all(|mark| mark.kind != Kind::Pre) {
        return without_blocks(text, marks);
    }
    let source: Vec<_> = text.encode_utf16().collect();
    let mut marks = marks::normalize(marks, source.len(), marks::Priority::Input, |a, b| a == b);
    let first = marks.partition_point(|m| m.kind < Kind::Pre);
    let past = marks.partition_point(|m| m.kind <= Kind::Pre);
    let blocks = &marks[first..past];
    let mut fenced = Vec::new();
    for (index, &block) in blocks.iter().enumerate() {
        // Two touching fences have no textual boundary; preserve both native
        // code attributes rather than making an ambiguous run of backticks.
        if index > 0 && blocks[index - 1].end == block.start
            || blocks.get(index + 1).is_some_and(|next| block.end == next.start)
            || block.start > 0 && source[block.start as usize - 1] == 96
            || source.get(block.end as usize) == Some(&96)
            || !can_name_a_language(languages.get(block.payload).copied().unwrap_or_default())
        {
            continue;
        }
        fenced.push(block);
    }
    let check_fences = source.contains(&96)
        || text.as_bytes().windows(2).any(|pair| pair[0] == pair[1] && matches!(pair[0], b'*' | b'_' | b'~' | b'|'));
    let edits = loop {
        let edits = add_fences(&source, &fenced, languages);
        if !check_fences {
            break edits;
        }
        let mut units = edits.units.clone();
        units.extend_from_slice(&source[edits.changes.last().map_or(0, |e| e.end as usize)..]);
        if units.len() > marks::LIMIT {
            break edits;
        }
        let found: Vec<_> = marks::scan(&units).filter(|m| m.kind == Kind::Pre).map(|m| m.full).collect();
        let mut pairs = edits.changes.chunks_exact(2);
        let count = fenced.len();
        fenced.retain(|_| {
            pairs.next().is_some_and(|pair| found.contains(&(pair[0].before as usize..pair[1].after as usize)))
        });
        if fenced.len() == count {
            break edits;
        }
    };
    marks.retain(|mark| mark.kind != Kind::Pre || fenced.binary_search_by_key(&mark.start, |block| block.start).is_err());
    edits.finish(&source, marks, true)
}

/// The field's existing decoder restores native attributes by their original
/// position, whereas the input to `fence_blocks` identifies pre languages by
/// an index in the separate language table. Map only retained pre attributes.
pub fn fence_for_attributes(text: &str, marks: &[Mark], languages: &[&str]) -> Draft {
    let mut draft = fence_blocks(text, marks, languages);
    if draft.marks.iter().any(|m| m.kind == Kind::Pre) {
        let mut original = vec![None; languages.len()];
        for (index, mark) in marks.iter().enumerate().filter(|(_, m)| m.kind == Kind::Pre) {
            if let Some(slot) = original.get_mut(mark.payload) {
                slot.get_or_insert(index);
            }
        }
        for mark in draft.marks.iter_mut().filter(|m| m.kind == Kind::Pre) {
            if let Some(index) = original.get(mark.payload).copied().flatten() {
                mark.payload = index;
            } else if let Some(index) = marks.iter().position(|m| m.kind == Kind::Pre && m.payload == mark.payload) {
                mark.payload = index;
            }
        }
    }
    draft
}
