#![forbid(unsafe_code)]

mod dictation;
mod edits;
mod hunks;
mod output;
mod table;

use std::collections::BTreeMap;

use output::Output;

pub use dictation::dictation_changes;
pub use edits::{Edit, Kind, between as edits};

pub const CONTEXT_LINES: usize = 3;
pub const MAX_CELLS: usize = 1_000_000;
pub const MAX_OUTPUT: usize = 400_000;

const UNSIGNED: [&str; 2] = ["signature.json", "integrity.sha256"];

pub fn hunks(old: &[&str], new: &[&str]) -> Vec<String> {
    hunks::lines(&edits::between(old, new))
}

pub fn unified(old: &[(&str, &[u8])], new: &[(&str, &[u8])]) -> Option<String> {
    let mut files: BTreeMap<&str, [Option<&[u8]>; 2]> = BTreeMap::new();
    for (side, list) in [old, new].into_iter().enumerate() {
        for &(path, data) in list {
            if !path.is_ascii() {
                return None;
            }
            files.entry(path).or_default()[side] = Some(data);
        }
    }
    Some(unified_ordered(files.into_iter().map(|(path, [before, after])| (path, before, after))))
}

pub fn unified_ordered<'a>(files: impl IntoIterator<Item = (&'a str, Option<&'a [u8]>, Option<&'a [u8]>)>) -> String {
    let mut output = Output::default();
    for (path, before, after) in files {
        if before == after || UNSIGNED.contains(&path) {
            continue;
        }
        let texts = (text(before), text(after));
        let fits = match texts {
            (Some(old), Some(new)) if !path.starts_with("assets/") => {
                let old_name = if before.is_none() { ["/dev/null", ""] } else { ["a/", path] };
                let new_name = if after.is_none() { ["/dev/null", ""] } else { ["b/", path] };
                output.line(&["--- ", old_name[0], old_name[1]])
                    && output.line(&["+++ ", new_name[0], new_name[1]])
                    && hunks::write(&edits::between(&lines(old), &lines(new)), &mut output)
            }
            _ => {
                let kind = if before.is_none() {
                    " added"
                } else if after.is_none() {
                    " removed"
                } else {
                    " changed"
                };
                output.line(&["Binary ", path, kind])
            }
        };
        if !fits {
            break;
        }
    }
    output.finish()
}

fn text(data: Option<&[u8]>) -> Option<&str> {
    std::str::from_utf8(data.unwrap_or_default()).ok()
}

fn lines(text: &str) -> Vec<&str> {
    if text.is_empty() { Vec::new() } else { text.split('\n').collect() }
}
