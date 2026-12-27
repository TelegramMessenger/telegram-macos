use loom_bridge::{LoomBridgeAnswer, bytes};
use std::str;
use telegram_selection_copy::{Kind, Mark, copy as copy_selection};

struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.rest.split_at_checked(count)?;
        self.rest = tail;
        Some(head)
    }

    fn u8(&mut self) -> Option<u8> {
        Some(self.take(1)?[0])
    }

    fn u32(&mut self) -> Option<u32> {
        let bytes: [u8; 4] = self.take(4)?.try_into().ok()?;
        Some(u32::from_le_bytes(bytes))
    }

    fn len(&mut self) -> Option<usize> {
        self.u32()?.try_into().ok()
    }

    fn utf16(&mut self) -> Option<Vec<u16>> {
        let count = self.len()?;
        let bytes = self.take(count.checked_mul(2)?)?;
        let mut units = Vec::with_capacity(count);
        for chunk in bytes.chunks_exact(2) {
            units.push(u16::from_le_bytes([chunk[0], chunk[1]]));
        }
        Some(units)
    }

    fn str(&mut self) -> Option<&'a str> {
        let count = self.len()?;
        str::from_utf8(self.take(count)?).ok()
    }
}

fn kind(code: u8) -> Option<Kind> {
    Some(match code {
        0 => Kind::Bold,
        1 => Kind::Italic,
        2 => Kind::Strike,
        3 => Kind::Underline,
        4 => Kind::Spoiler,
        5 => Kind::Code,
        6 => Kind::Url,
        7 => Kind::Mention,
        8 => Kind::Pre,
        9 => Kind::Quote,
        10 => Kind::Link,
        11 => Kind::Boundary,
        12 => Kind::Emoji,
        13 => Kind::Replacement,
        _ => return None,
    })
}

fn kind_code(kind: Kind) -> u8 {
    match kind {
        Kind::Bold => 0,
        Kind::Italic => 1,
        Kind::Strike => 2,
        Kind::Underline => 3,
        Kind::Spoiler => 4,
        Kind::Code => 5,
        Kind::Url => 6,
        Kind::Mention => 7,
        Kind::Pre => 8,
        Kind::Quote => 9,
        Kind::Link => 10,
        Kind::Boundary => 11,
        Kind::Emoji => 12,
        Kind::Replacement => 13,
    }
}

fn push_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub fn copy(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let source = reader.utf16()?;
        let start = reader.len()?;
        let fragment = reader.utf16()?;
        let url_count = reader.len()?;
        if url_count > reader.rest.len() / 4 {
            return None;
        }
        let mut urls = Vec::with_capacity(url_count);
        for _ in 0..url_count {
            urls.push(reader.str()?);
        }
        let repl_count = reader.len()?;
        if repl_count > reader.rest.len() / 4 {
            return None;
        }
        let mut repl_storage = Vec::with_capacity(repl_count);
        for _ in 0..repl_count {
            repl_storage.push(reader.utf16()?);
        }
        let replacements: Vec<&[u16]> = repl_storage.iter().map(Vec::as_slice).collect();
        let mark_count = reader.len()?;
        if mark_count > reader.rest.len() / 13 {
            return None;
        }
        let mut marks = Vec::with_capacity(mark_count);
        for _ in 0..mark_count {
            let k = kind(reader.u8()?)?;
            let lo = reader.len()?;
            let hi = reader.len()?;
            let payload = reader.len()?;
            marks.push(Mark {
                range: lo..hi,
                kind: k,
                payload,
            });
        }
        if !reader.rest.is_empty() {
            return None;
        }
        let selection = copy_selection(&source, start, &fragment, &marks, &urls, &replacements)?;
        let text_bytes = selection.text.as_bytes();
        let mut out = Vec::with_capacity(8 + text_bytes.len() + selection.attributes.len() * 13);
        push_u32(&mut out, u32::try_from(text_bytes.len()).ok()?);
        out.extend_from_slice(text_bytes);
        push_u32(&mut out, u32::try_from(selection.attributes.len()).ok()?);
        for attr in selection.attributes {
            out.push(kind_code(attr.kind));
            push_u32(&mut out, u32::try_from(attr.range.start).ok()?);
            push_u32(&mut out, u32::try_from(attr.range.end).ok()?);
            push_u32(&mut out, u32::try_from(attr.payload).ok()?);
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    fn push_u16s(out: &mut Vec<u8>, s: &str) {
        let units: Vec<u16> = s.encode_utf16().collect();
        push_u32(out, units.len() as u32);
        for u in units {
            out.extend_from_slice(&u.to_le_bytes());
        }
    }

    #[test]
    fn copies_formatted_selection_and_refuses_malformed_input() {
        let mut req = Vec::new();
        push_u16s(&mut req, "hi x world");
        push_u32(&mut req, 0);
        push_u16s(&mut req, "hi x world");
        push_u32(&mut req, 1);
        push_u32(&mut req, 11);
        req.extend_from_slice(b"https://t.m");
        push_u32(&mut req, 1);
        push_u16s(&mut req, "😀");
        push_u32(&mut req, 3);
        req.push(0);
        for v in [0u32, 10, 0] {
            push_u32(&mut req, v);
        }
        req.push(10);
        for v in [5u32, 10, 0] {
            push_u32(&mut req, v);
        }
        req.push(13);
        for v in [3u32, 4, 0] {
            push_u32(&mut req, v);
        }
        let id = answer_id(copy(0, &req)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        let mut r = Reader { rest: &data };
        assert_eq!(r.str(), Some("hi 😀 world"));
        assert_eq!(r.len(), Some(3));
        assert!(answer_id(copy(0, &req[..req.len() - 1])).is_none());
    }
}
