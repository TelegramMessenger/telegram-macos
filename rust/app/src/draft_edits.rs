use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::str;
use telegram_draft_edits::{
    Draft, Kind, Mark, Shortcuts, expand_shortcuts, fence_blocks, literal_ranges,
};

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

    fn languages(&mut self) -> Option<Vec<&'a str>> {
        let count = self.len()?;
        if count > self.rest.len() / 8 {
            return None;
        }
        (0..count).map(|_| self.str()).collect()
    }

    fn marks(&mut self) -> Option<Vec<Mark>> {
        let count = self.len()?;
        if count > self.rest.len() / 25 {
            return None;
        }
        let mut marks = Vec::with_capacity(count);
        for _ in 0..count {
            let kind = kind(self.u8()?)?;
            let start = self.i64()?.clamp(isize::MIN as i64, isize::MAX as i64) as isize;
            let end = self.i64()?.clamp(isize::MIN as i64, isize::MAX as i64) as isize;
            let payload = self.len()?;
            marks.push(Mark {
                kind,
                start,
                end,
                payload,
            });
        }
        Some(marks)
    }
}

fn kind(code: u8) -> Option<Kind> {
    Some(match code {
        0 => Kind::Bold,
        1 => Kind::Italic,
        2 => Kind::Pre,
        3 => Kind::Code,
        4 => Kind::Strike,
        5 => Kind::Mention,
        6 => Kind::Url,
        7 => Kind::Spoiler,
        8 => Kind::Underline,
        9 => Kind::Animated,
        10 => Kind::Date,
        11 => Kind::Quote,
        12 => Kind::AnalyticsExcluded,
        _ => return None,
    })
}

fn kind_code(kind: Kind) -> u8 {
    match kind {
        Kind::Bold => 0,
        Kind::Italic => 1,
        Kind::Pre => 2,
        Kind::Code => 3,
        Kind::Strike => 4,
        Kind::Mention => 5,
        Kind::Url => 6,
        Kind::Spoiler => 7,
        Kind::Underline => 8,
        Kind::Animated => 9,
        Kind::Date => 10,
        Kind::Quote => 11,
        Kind::AnalyticsExcluded => 12,
    }
}

fn push_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_i64(out: &mut Vec<u8>, value: i64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_bytes(out: &mut Vec<u8>, data: &[u8]) {
    push_u64(out, data.len() as u64);
    out.extend_from_slice(data);
}

fn encode_draft(draft: Draft) -> Vec<u8> {
    let mut out = Vec::with_capacity(32 + draft.text.len() + draft.marks.len() * 25);
    push_bytes(&mut out, draft.text.as_bytes());
    push_u64(&mut out, draft.selection.start as u64);
    push_u64(&mut out, draft.selection.end as u64);
    push_u64(&mut out, draft.marks.len() as u64);
    for mark in draft.marks {
        out.push(kind_code(mark.kind));
        push_i64(&mut out, mark.start as i64);
        push_i64(&mut out, mark.end as i64);
        push_u64(&mut out, mark.payload as u64);
    }
    out
}

pub fn shortcuts(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let mut reader = Reader { rest: input };
            let count = reader.len()?;
            if count > reader.rest.len() / 16 {
                return None;
            }
            let mut pairs = Vec::with_capacity(count);
            for _ in 0..count {
                pairs.push((reader.str()?, reader.str()?));
            }
            if !reader.rest.is_empty() {
                return None;
            }
            Some(pairs.into_iter().collect::<Shortcuts>())
        },
    )
}

pub fn expand(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let table = find::<Shortcuts>(id)?;
        let mut reader = Reader { rest: input };
        let text = reader.str()?;
        let sel_start = reader.len()?;
        let sel_end = reader.len()?;
        let marks = reader.marks()?;
        if !reader.rest.is_empty() {
            return None;
        }
        Some(encode_draft(expand_shortcuts(
            text,
            &marks,
            sel_start..sel_end,
            &table,
        )))
    })
}

pub fn fence(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let text = reader.str()?;
        let languages = reader.languages()?;
        let marks = reader.marks()?;
        if !reader.rest.is_empty() {
            return None;
        }
        Some(encode_draft(fence_blocks(text, &marks, &languages)))
    })
}

pub fn message_parts(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let text = reader.str()?;
        let languages = reader.languages()?;
        let marks = reader.marks()?;
        if !reader.rest.is_empty() {
            return None;
        }
        if marks.iter().any(|m| match m.kind {
            Kind::Pre => m.payload >= languages.len(),
            Kind::Mention | Kind::Url | Kind::Animated | Kind::Date | Kind::Quote => marks
                .get(m.payload)
                .is_none_or(|source| source.kind != m.kind),
            _ => false,
        }) {
            return None;
        }
        let messages =
            telegram_message_parts::split(text, &marks, &languages, limit.try_into().ok()?);
        let capacity =
            8 + messages.parts.len() * 24 + messages.text.len() + messages.marks.len() * 25;
        let mut out = Vec::with_capacity(capacity);
        push_u64(&mut out, messages.parts.len() as u64);
        let ascii = text.is_ascii();
        for part in messages.parts {
            push_u64(&mut out, part.source_end as u64);
            let units = &messages.text[part.text];
            if ascii {
                push_u64(&mut out, units.len() as u64);
                out.extend(units.iter().map(|&u| u as u8));
            } else {
                push_bytes(&mut out, String::from_utf16(units).ok()?.as_bytes());
            }
            push_u64(&mut out, part.marks.len() as u64);
            for mark in &messages.marks[part.marks] {
                out.push(kind_code(mark.kind));
                push_u64(&mut out, mark.start as u64);
                push_u64(&mut out, mark.end as u64);
                if mark.kind == Kind::Pre {
                    push_bytes(&mut out, messages.languages.get(mark.payload)?.as_bytes());
                } else {
                    push_u64(&mut out, mark.payload as u64);
                }
            }
        }
        Some(out)
    })
}

pub fn literals(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let text = reader.str()?;
        let marks = reader.marks()?;
        if !reader.rest.is_empty() {
            return None;
        }
        let ranges = literal_ranges(text, &marks);
        let mut out = Vec::with_capacity(8 + ranges.len() * 16);
        push_u64(&mut out, ranges.len() as u64);
        for range in ranges {
            push_u64(&mut out, range.start as u64);
            push_u64(&mut out, range.end as u64);
        }
        Some(out)
    })
}

pub fn find_shortcuts(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let table = find::<Shortcuts>(id)?;
        let mut reader = Reader { rest: input };
        let text = reader.str()?;
        let skip_count = reader.len()?;
        if skip_count > reader.rest.len() / 16 {
            return None;
        }
        let mut skipping = Vec::with_capacity(skip_count);
        for _ in 0..skip_count {
            let start = reader.len()?;
            let end = reader.len()?;
            if start > end {
                return None;
            }
            skipping.push(start..end);
        }
        if !reader.rest.is_empty() {
            return None;
        }
        let found = table.find(text, &skipping);
        let mut out = Vec::with_capacity(8 + found.len() * 28);
        push_u64(&mut out, found.len() as u64);
        for (range, emoji) in found {
            push_u64(&mut out, range.start as u64);
            push_u64(&mut out, range.end as u64);
            push_bytes(&mut out, emoji.as_bytes());
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn shortcuts_fence_literals_and_malformed_inputs() {
        let mut tbl = Vec::new();
        push_u64(&mut tbl, 1);
        push_bytes(&mut tbl, b":grin:");
        push_bytes(&mut tbl, "😁".as_bytes());
        let handle = answer_id(shortcuts(0, &tbl)).unwrap();
        assert!(answer_id(shortcuts(0, &tbl[..tbl.len() - 1])).is_none());

        let mut req = Vec::new();
        push_bytes(&mut req, b"hi :grin: `:grin:`");
        push_u64(&mut req, 0);
        push_u64(&mut req, 0);
        push_u64(&mut req, 0);
        let out_id = answer_id(expand(handle, &req)).unwrap();
        let data = find::<Vec<u8>>(out_id).unwrap();
        let mut r = Reader { rest: &data };
        assert_eq!(r.str(), Some("hi 😁 `:grin:`"));
        assert!(answer_id(expand(u64::MAX, &req)).is_none());
        assert!(answer_id(expand(handle, &req[..req.len() - 1])).is_none());

        let mut f = Vec::new();
        push_bytes(&mut f, b"code");
        push_u64(&mut f, 1);
        push_bytes(&mut f, b"swift");
        push_u64(&mut f, 1);
        f.push(2);
        push_i64(&mut f, 0);
        push_i64(&mut f, 4);
        push_u64(&mut f, 0);
        let f_id = answer_id(fence(0, &f)).unwrap();
        let f_data = find::<Vec<u8>>(f_id).unwrap();
        let mut fr = Reader { rest: &f_data };
        assert_eq!(fr.str(), Some("```swift\ncode```"));
        assert!(answer_id(fence(0, &f[..f.len() - 1])).is_none());

        let mut find_req = Vec::new();
        push_bytes(&mut find_req, b":grin: :grin:");
        push_u64(&mut find_req, 1);
        push_u64(&mut find_req, 0);
        push_u64(&mut find_req, 6);
        let found_id = answer_id(find_shortcuts(handle, &find_req)).unwrap();
        let found_data = find::<Vec<u8>>(found_id).unwrap();
        let mut mr = Reader { rest: &found_data };
        assert_eq!(mr.len(), Some(1));
        assert_eq!(
            (mr.len(), mr.len(), mr.str()),
            (Some(7), Some(13), Some("😁"))
        );
        assert!(mr.rest.is_empty());

        let mut lit = Vec::new();
        push_bytes(&mut lit, b"a `b`");
        push_u64(&mut lit, 0);
        let lit_id = answer_id(literals(0, &lit)).unwrap();
        let lit_data = find::<Vec<u8>>(lit_id).unwrap();
        let mut lr = Reader { rest: &lit_data };
        assert_eq!(lr.len(), Some(1));
        assert_eq!((lr.len(), lr.len()), (Some(3), Some(4)));
    }
}
