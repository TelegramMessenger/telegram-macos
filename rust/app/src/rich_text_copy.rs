use loom_bridge::{LoomBridgeAnswer, bytes};
use std::str;
use telegram_rich_text_copy::{Style, copy as make_copy};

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

    fn u64(&mut self) -> Option<u64> {
        let bytes: [u8; 8] = self.take(8)?.try_into().ok()?;
        Some(u64::from_le_bytes(bytes))
    }

    fn i64(&mut self) -> Option<i64> {
        let bytes: [u8; 8] = self.take(8)?.try_into().ok()?;
        Some(i64::from_le_bytes(bytes))
    }

    fn len(&mut self) -> Option<usize> {
        self.u64()?.try_into().ok()
    }

    fn str(&mut self) -> Option<&'a str> {
        let count = self.len()?;
        str::from_utf8(self.take(count)?).ok()
    }
}

fn bound(value: i64) -> isize {
    value.clamp(isize::MIN as i64, isize::MAX as i64) as isize
}

fn push_bytes(out: &mut Vec<u8>, data: &[u8]) {
    out.extend_from_slice(&(data.len() as u64).to_le_bytes());
    out.extend_from_slice(data);
}

pub fn copy(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let text = reader.str()?;
        let count = reader.len()?;
        if count > reader.rest.len() / 17 {
            return None;
        }
        let mut marks = Vec::with_capacity(count);
        for _ in 0..count {
            let kind = reader.u8()?;
            let start = bound(reader.i64()?);
            let end = bound(reader.i64()?);
            let style = match kind {
                0 => Style::Quote,
                1 => Style::Pre,
                2 => Style::Link(reader.str()?),
                3 => Style::Bold,
                4 => Style::Italic,
                5 => Style::Underline,
                6 => Style::Strikethrough,
                7 => Style::Code,
                _ => return None,
            };
            marks.push((start..end, style));
        }
        if !reader.rest.is_empty() {
            return None;
        }
        let result = make_copy(text, &marks);
        let mut out = Vec::with_capacity(17 + result.html.len() + result.rtf.len());
        out.push(u8::from(result.is_styled));
        push_bytes(&mut out, result.html.as_bytes());
        push_bytes(&mut out, result.rtf.as_bytes());
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn pack(text: &str, marks: &[(u8, i64, i64, Option<&str>)]) -> Vec<u8> {
        let mut out = Vec::new();
        push_bytes(&mut out, text.as_bytes());
        out.extend_from_slice(&(marks.len() as u64).to_le_bytes());
        for &(kind, start, end, link) in marks {
            out.push(kind);
            out.extend_from_slice(&start.to_le_bytes());
            out.extend_from_slice(&end.to_le_bytes());
            if let Some(url) = link {
                push_bytes(&mut out, url.as_bytes());
            }
        }
        out
    }

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn valid_copy_encodes_styled_html_and_rtf() {
        let input = pack("a b", &[(3, 0, 1, None)]);
        let id = answer_id(copy(0, &input)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        let mut reader = Reader { rest: &data };
        assert_eq!(reader.u8(), Some(1));
        assert_eq!(
            reader.str(),
            Some("<meta charset=\"utf-8\"><span style=\"white-space:pre-wrap\"><b>a</b> b</span>")
        );
        assert!(reader.str().unwrap().contains("{\\b a}{ b}"));
        assert!(reader.rest.is_empty());
    }

    #[test]
    fn truncated_trailing_bad_utf8_and_unknown_kinds_are_refused() {
        let valid = pack("x", &[(2, 0, 1, Some("https://a"))]);
        assert!(answer_id(copy(0, &valid)).is_some());
        assert!(answer_id(copy(0, &valid[..valid.len() - 1])).is_none());
        let mut trailing = valid.clone();
        trailing.push(0);
        assert!(answer_id(copy(0, &trailing)).is_none());
        assert!(answer_id(copy(0, &pack("x", &[(8, 0, 1, None)]))).is_none());
        let mut bad_utf8 = Vec::new();
        push_bytes(&mut bad_utf8, &[0xff]);
        bad_utf8.extend_from_slice(&0u64.to_le_bytes());
        assert!(answer_id(copy(0, &bad_utf8)).is_none());
    }
}
