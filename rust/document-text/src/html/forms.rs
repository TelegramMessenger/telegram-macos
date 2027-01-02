use super::{is_space, tags::decoded};
use crate::scan::find_byte;

const LONGEST_TEXT: usize = 1 << 20;

/// The text of a `<textarea>` starts after its open tag and ends at `</textarea`. It is raw text, so tags inside
/// it are not markup, and the line breaks it holds are kept (its first line break is not part of the value).
pub(super) fn textarea(bytes: &[u8], start: usize) -> Option<(Vec<u8>, usize)> {
    let mut cursor = start;
    while let Some(open) = find_byte(bytes, cursor, b'<') {
        cursor = open + 1;
        let name = bytes.get(open + 2..open + 10)?;
        let is_close = bytes[open + 1] == b'/' && name.eq_ignore_ascii_case(b"textarea");
        if !is_close || !bytes.get(open + 10).is_some_and(|&next| is_space(next) || next == b'>' || next == b'/') {
            continue;
        }
        let end = find_byte(bytes, open + 10, b'>')? + 1;
        let raw = &bytes[start..open];
        if raw.len() > LONGEST_TEXT {
            return None;
        }
        let text = decoded(raw);
        let text = text.strip_prefix(b"\n").unwrap_or(&text);
        return Some((text.to_vec(), end));
    }
    None
}
