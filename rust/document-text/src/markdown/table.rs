use std::ops::Range;

use super::text::{is_space, trimmed};

pub(super) fn last_line(content: &[u8]) -> usize {
    let whole = &content[..content.len().saturating_sub(1)];
    whole.iter().rposition(|&byte| byte == b'\n').map_or(0, |place| place + 1)
}

pub(super) fn push_cells(row: &[u8], output: &mut Vec<u8>) -> Vec<Range<usize>> {
    let end = trimmed(row, 0..row.len()).end;
    let mut cells = Vec::new();
    let mut start = output.len();
    let mut index = usize::from(end > 0 && row[0] == b'|');
    while index < end {
        match row[index] {
            b'|' => {
                cells.push(trimmed(output, start..output.len()));
                start = output.len();
            }
            b'\\' if index + 1 < end && row[index + 1] == b'\\' => {
                output.push(b'\\');
                output.push(b'\\');
                index += 1;
            }
            b'\\' if index + 1 < end && row[index + 1] == b'|' => {
                output.push(b'|');
                index += 1;
            }
            byte => output.push(byte),
        }
        index += 1;
    }
    let last = trimmed(output, start..output.len());
    if !last.is_empty() {
        cells.push(last);
    }
    cells
}

pub(super) fn unescape_pipes(content: &mut Vec<u8>, start: usize) {
    let mut kept = start;
    let mut index = start;
    while index < content.len() {
        if content[index] == b'\\' && content.get(index + 1) == Some(&b'\\') {
            content[kept] = b'\\';
            content[kept + 1] = b'\\';
            kept += 2;
            index += 2;
            continue;
        }
        if content[index] != b'\\' || content.get(index + 1) != Some(&b'|') {
            content[kept] = content[index];
            kept += 1;
        }
        index += 1;
    }
    content.truncate(kept);
}

pub(super) fn alignments(row: &[u8]) -> Option<Vec<u8>> {
    let is_mark = |&byte: &u8| matches!(byte, b'|' | b':' | b'-') || is_space(byte);
    let row = &row[trimmed(row, 0..row.len())];
    if row.is_empty() || !row.iter().all(is_mark) {
        return None;
    }
    let mut parts: Vec<&[u8]> = row.split(|&byte| byte == b'|').collect();
    if parts.len() > 1 && parts[0].is_empty() {
        parts.remove(0);
    }
    if parts.len() > 1 && parts[parts.len() - 1].is_empty() {
        parts.pop();
    }
    parts
        .into_iter()
        .map(|part| {
            let mark = &part[trimmed(part, 0..part.len())];
            let is_left = mark.first() == Some(&b':');
            let is_right = mark.len() > 1 && mark.last() == Some(&b':');
            let dashes = &mark[usize::from(is_left)..mark.len() - usize::from(is_right)];
            if dashes.is_empty() || dashes.iter().any(|&byte| byte != b'-') {
                return None;
            }
            Some(match (is_left, is_right) {
                (true, true) => 1,
                (false, true) => 2,
                _ => 0,
            })
        })
        .collect()
}
