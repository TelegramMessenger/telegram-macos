//! Spans that Apple Mail, Notes and TextEdit use to keep spaces and tab stops.

use super::tags::decoded;

const CONVERTED_SPACE: &[u8] = b"Apple-converted-space";
const TAB_SPAN: &[u8] = b"Apple-tab-span";

pub(super) enum Filler {
    Spaces(usize),
    Tabs(usize),
}

impl Filler {
    pub fn text(&self) -> String {
        match *self {
            Self::Spaces(count) => " ".repeat(count),
            Self::Tabs(count) => "\t".repeat(count),
        }
    }
}

fn has_class(tag: &[u8], class: &[u8]) -> bool {
    let is_edge = |byte: Option<&u8>| byte.is_none_or(|byte| matches!(byte, b' ' | b'"' | b'\'' | b'\t' | b'\n' | b'='));
    tag.windows(class.len()).enumerate().any(|(at, part)| {
        part == class && is_edge(at.checked_sub(1).and_then(|before| tag.get(before))) && is_edge(tag.get(at + class.len()))
    })
}

/// A `<span class="Apple-converted-space">` or `<span class="Apple-tab-span">` that holds only
/// its no-break spaces or tab characters, and the position after its closing tag.
pub(super) fn filler(bytes: &[u8], name: &[u8], start: usize, end: usize) -> Option<(Filler, usize)> {
    if !name.eq_ignore_ascii_case(b"span") {
        return None;
    }
    let tag = &bytes[start..end];
    let is_space = has_class(tag, CONVERTED_SPACE);
    if !is_space && !has_class(tag, TAB_SPAN) {
        return None;
    }
    let close = end + bytes.get(end..)?.iter().position(|&byte| byte == b'<')?;
    let rest = &bytes[close..];
    let is_closing = rest.len() > 6
        && rest[..2] == *b"</"
        && rest[2..6].eq_ignore_ascii_case(b"span")
        && matches!(rest[6], b'>' | b' ' | b'/' | b'\t' | b'\n');
    if !is_closing {
        return None;
    }
    let after = close + rest.iter().position(|&byte| byte == b'>')? + 1;
    let content = decoded(&bytes[end..close]);
    let content = str::from_utf8(&content).ok()?;
    if is_space {
        let count = content.chars().count();
        let is_filler = content.chars().all(|letter| letter == '\u{a0}' || letter == ' ');
        return (count > 0 && count <= 64 && is_filler).then_some((Filler::Spaces(count), after));
    }
    let count = content.matches('\t').count();
    let is_filler = content.chars().all(|letter| letter == '\t' || letter == ' ' || letter == '\n');
    (count > 0 && count <= 64 && is_filler).then_some((Filler::Tabs(count), after))
}
