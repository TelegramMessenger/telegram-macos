use super::tags::attribute;
use crate::scan::find_byte;

const MOST_OPTIONS: usize = 4_096;

/// The options of a `<select>` that a copy shows: those with `selected` (only the last one unless the list is
/// `multiple`). Lists where no option says `selected` are not changed.
pub(super) struct Choice {
    shown: Vec<usize>,
    seen: usize,
}

impl Choice {
    pub fn new(bytes: &[u8], start: usize, end: usize) -> Option<Self> {
        let is_multiple = attribute(&bytes[start..end], b"multiple").is_some();
        let mut selected = Vec::new();
        let mut count = 0;
        let mut cursor = end;
        while let Some(open) = find_byte(bytes, cursor, b'<') {
            cursor = open + 1;
            let rest = &bytes[open + 1..];
            let is_named = |name: &[u8]| {
                rest.len() > name.len()
                    && rest[..name.len()].eq_ignore_ascii_case(name)
                    && !rest[name.len()].is_ascii_alphanumeric()
            };
            if rest.first() == Some(&b'/') && rest[1..].len() > 6 && rest[1..7].eq_ignore_ascii_case(b"select") {
                break;
            }
            if !is_named(b"option") {
                continue;
            }
            let tag_end = find_byte(bytes, open, b'>').unwrap_or(bytes.len());
            if attribute(&bytes[open..(tag_end + 1).min(bytes.len())], b"selected").is_some() {
                selected.push(count);
            }
            count += 1;
            if count > MOST_OPTIONS {
                return None;
            }
        }
        if !is_multiple && selected.len() > 1 {
            selected.drain(..selected.len() - 1);
        }
        (!selected.is_empty()).then_some(Self { shown: selected, seen: 0 })
    }

    pub fn shows_next(&mut self) -> bool {
        self.seen += 1;
        self.shown.contains(&(self.seen - 1))
    }
}
