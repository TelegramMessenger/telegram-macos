use std::ops::Range;

use telegram_characters::cluster_end;

use crate::edits::{Kind, common, shared_ends};

const MAX_CELLS: usize = 640_000;

fn characters(text: &str) -> Vec<&str> {
    let mut result = Vec::new();
    let mut start = 0;
    while start < text.len() {
        let end = cluster_end(text, start);
        result.push(&text[start..end]);
        start = end;
    }
    result
}

pub fn dictation_changes(before: &str, after: &str) -> Vec<Range<usize>> {
    if before == after || after.is_empty() {
        return Vec::new();
    }
    let old = characters(before);
    let new = characters(after);
    let (prefix, suffix) = shared_ends(&old, &new);
    let removed = &old[prefix..old.len() - suffix];
    let added = &new[prefix..new.len() - suffix];
    if added.is_empty() {
        return Vec::new();
    }
    let width = |chars: &[&str]| chars.iter().map(|c| c.encode_utf16().count()).sum::<usize>();
    let mut offset = width(&new[..prefix]);
    if removed.is_empty() || removed.len() > MAX_CELLS / added.len() {
        return std::iter::once(offset..offset + width(added)).collect();
    }
    let mut edits = Vec::with_capacity(removed.len() + added.len());
    common(removed, added, &mut edits);
    let mut changes: Vec<Range<usize>> = Vec::new();
    let written = edits.into_iter().filter(|(kind, _)| *kind != Kind::Removed);
    for ((kind, _), character) in written.zip(added) {
        let end = offset + character.encode_utf16().count();
        if kind == Kind::Added {
            if let Some(last) = changes.last_mut().filter(|last| last.end == offset) {
                last.end = end;
            } else {
                changes.push(offset..end);
            }
        }
        offset = end;
    }
    changes
}
