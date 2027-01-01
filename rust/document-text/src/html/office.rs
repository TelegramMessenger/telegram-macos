//! Markers that Word for the web writes into its clipboard HTML.

use super::tags::decoded;

const PARAGRAPH_MARK: &[u8] = b"EOP";

fn has_class(tag: &[u8], class: &[u8]) -> bool {
    let is_edge = |byte: Option<&u8>| byte.is_none_or(|byte| matches!(byte, b' ' | b'"' | b'\'' | b'\t' | b'\n' | b'='));
    tag.windows(class.len()).enumerate().any(|(at, part)| {
        part == class && is_edge(at.checked_sub(1).and_then(|before| tag.get(before))) && is_edge(tag.get(at + class.len()))
    })
}

/// The position after a `<span class="EOP ...">` that holds only a space or a no-break space,
/// the mark that ends every paragraph of Word for the web.
pub(super) fn paragraph_mark(bytes: &[u8], name: &[u8], start: usize, end: usize) -> Option<usize> {
    if !name.eq_ignore_ascii_case(b"span") || !has_class(&bytes[start..end], PARAGRAPH_MARK) {
        return None;
    }
    let close = end + bytes.get(end..)?.iter().position(|&byte| byte == b'<')?;
    let rest = &bytes[close..];
    let is_closing = rest.len() > 6
        && rest[..2] == *b"</"
        && rest[2..6].eq_ignore_ascii_case(b"span")
        && matches!(rest[6], b'>' | b' ' | b'/' | b'\t' | b'\n');
    let content = decoded(&bytes[end..close]);
    let is_blank = content.len() <= 16 && str::from_utf8(&content).is_ok_and(|text| {
        text.chars().all(|letter| letter == ' ' || letter == '\u{a0}' || letter == '\u{200b}' || letter == '\n')
    });
    (is_closing && is_blank).then(|| close + rest.iter().position(|&byte| byte == b'>').map_or(rest.len(), |at| at + 1))
}
