use loom_bridge::{LoomBridgeAnswer, bytes};
use std::str;
use telegram_text_paste::{Run, Style, is_self_referential, paste as convert_paste};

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

    fn len(&mut self) -> Option<usize> {
        self.u64()?.try_into().ok()
    }

    fn str(&mut self) -> Option<&'a str> {
        let count = self.len()?;
        str::from_utf8(self.take(count)?).ok()
    }
}

fn push_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_bytes(out: &mut Vec<u8>, data: &[u8]) {
    push_u64(out, data.len() as u64);
    out.extend_from_slice(data);
}

pub fn paste(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let count = reader.len()?;
        if count > reader.rest.len() / 9 {
            return None;
        }
        let mut runs = Vec::with_capacity(count);
        for _ in 0..count {
            let flags = reader.u8()?;
            if flags & 0x80 != 0 {
                return None;
            }
            let text = reader.str()?;
            let link = if flags & 0x20 != 0 {
                Some(reader.str()?)
            } else {
                None
            };
            let attachment = if flags & 0x40 != 0 {
                Some(reader.len()?)
            } else {
                None
            };
            runs.push(Run {
                text,
                bold: flags & 0x01 != 0,
                italic: flags & 0x02 != 0,
                monospaced: flags & 0x04 != 0,
                underline: flags & 0x08 != 0,
                strikethrough: flags & 0x10 != 0,
                link,
                attachment,
            });
        }
        if !reader.rest.is_empty() {
            return None;
        }
        let result = convert_paste(&runs);
        let mut out = Vec::with_capacity(
            24 + result.text.len() + result.styles.len() * 20 + result.attachments.len() * 8,
        );
        push_bytes(&mut out, result.text.as_bytes());
        push_u64(&mut out, result.styles.len() as u64);
        for (range, style) in result.styles {
            let kind: u8 = match style {
                Style::Bold => 0,
                Style::Italic => 1,
                Style::Code => 2,
                Style::Strikethrough => 3,
                Style::Underline => 4,
                Style::Url(_) => 5,
            };
            out.push(kind);
            push_u64(&mut out, range.start as u64);
            push_u64(&mut out, range.end as u64);
            if let Style::Url(url) = style {
                push_bytes(&mut out, url.as_bytes());
            }
        }
        push_u64(&mut out, result.attachments.len() as u64);
        for index in result.attachments {
            push_u64(&mut out, index as u64);
        }
        Some(out)
    })
}

pub fn self_referential(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 1 {
        return false;
    }
    let mut reader = Reader { rest: input };
    let (Some(label), Some(url)) = (reader.str(), reader.str()) else {
        return false;
    };
    if !reader.rest.is_empty() {
        return false;
    }
    output[0] = u8::from(is_self_referential(label, url));
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn pack_runs(runs: &[(u8, &str, Option<&str>, Option<u64>)]) -> Vec<u8> {
        let mut out = Vec::new();
        push_u64(&mut out, runs.len() as u64);
        for &(flags, text, link, att) in runs {
            out.push(flags);
            push_bytes(&mut out, text.as_bytes());
            if let Some(url) = link {
                push_bytes(&mut out, url.as_bytes());
            }
            if let Some(idx) = att {
                push_u64(&mut out, idx);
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
    fn paste_and_self_ref_work_and_refuse_malformed_input() {
        let input = pack_runs(&[
            (0x01, "\nhello ", None, None),
            (0x20 | 0x40, "site\n", Some("https://telegram.org"), Some(3)),
        ]);
        let id = answer_id(paste(0, &input)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        let mut r = Reader { rest: &data };
        assert_eq!(r.str(), Some("hello site"));
        assert_eq!(r.len(), Some(2));
        assert_eq!(r.u8(), Some(0));
        assert_eq!((r.u64(), r.u64()), (Some(0), Some(6)));
        assert_eq!(r.u8(), Some(5));
        assert_eq!((r.u64(), r.u64()), (Some(6), Some(10)));
        assert_eq!(r.str(), Some("https://telegram.org"));
        assert_eq!(r.len(), Some(1));
        assert_eq!(r.u64(), Some(3));
        assert!(r.rest.is_empty());

        assert!(answer_id(paste(0, &input[..input.len() - 1])).is_none());
        let mut trailing = input.clone();
        trailing.push(0);
        assert!(answer_id(paste(0, &trailing)).is_none());
        assert!(answer_id(paste(0, &pack_runs(&[(0x80, "x", None, None)]))).is_none());

        let mut pair = Vec::new();
        push_bytes(&mut pair, b"example.com");
        push_bytes(&mut pair, b"https://example.com/");
        let mut out = [0u8; 1];
        assert!(self_referential(0, &pair, &mut out));
        assert_eq!(out[0], 1);
        assert!(!self_referential(0, &pair, &mut []));
        assert!(!self_referential(0, &pair[..pair.len() - 1], &mut out));
    }
}
