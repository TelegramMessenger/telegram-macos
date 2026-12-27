#![forbid(unsafe_code)]

mod edits;
mod hunks;
mod output;
mod table;

use std::collections::BTreeMap;

use output::Output;

pub const CONTEXT_LINES: usize = 3;
pub const MAX_CELLS: usize = 1_000_000;
pub const MAX_OUTPUT: usize = 400_000;

const UNSIGNED: [&str; 2] = ["signature.json", "integrity.sha256"];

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
    let mut output = Output::default();
    for (path, [before, after]) in files {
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
    Some(output.finish())
}

fn text(data: Option<&[u8]>) -> Option<&str> {
    std::str::from_utf8(data.unwrap_or_default()).ok()
}

fn lines(text: &str) -> Vec<&str> {
    if text.is_empty() {
        return Vec::new();
    }
    let mut lines = Vec::new();
    let mut start = 0;
    for (end, _) in text.match_indices('\n') {
        if cfg!(target_vendor = "apple") || !text[..end].ends_with('\r') {
            lines.push(&text[start..end]);
            start = end + 1;
        }
    }
    lines.push(&text[start..]);
    lines
}
