use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::str;
use telegram_draft_edits::{
    Draft, Kind, Mark, Replacement, Shortcuts, expand_shortcuts, fence_for_attributes,
    fix_undefined_emoji, replace_selection,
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

    fn u32(&mut self) -> Option<u32> {
        let bytes: [u8; 4] = self.take(4)?.try_into().ok()?;
        Some(u32::from_le_bytes(bytes))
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

    fn len32(&mut self) -> Option<usize> {
        self.u32()?.try_into().ok()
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

fn push_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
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

pub fn shortcuts(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let table = telegram_emoji_glyphs::shortcuts();
            Some(
                table
                    .iter()
                    .map(|(alias, emoji)| (alias.as_str(), emoji.as_str()))
                    .collect::<Shortcuts>(),
            )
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

fn fix_symbols(input: &[u8]) -> Option<Vec<u8>> {
    let mut reader = Reader { rest: input };
    let count = reader.len32()?;
    let text = str::from_utf8(reader.take(count)?).ok()?;
    let mut ranges = Vec::with_capacity(reader.rest.len() / 16);
    while !reader.rest.is_empty() {
        ranges.push((reader.i64()?, reader.i64()?));
    }
    let text = fix_undefined_emoji(text, &mut ranges);
    let mut out = Vec::with_capacity(4 + text.len() + ranges.len() * 16);
    push_u32(&mut out, u32::try_from(text.len()).ok()?);
    out.extend_from_slice(text.as_bytes());
    for (start, end) in ranges {
        push_i64(&mut out, start);
        push_i64(&mut out, end);
    }
    Some(out)
}

fn replace(input: &[u8]) -> Option<Vec<u8>> {
    let mut reader = Reader { rest: input };
    let text = reader.str()?;
    let mut marks = reader.marks()?;
    let own = reader.len()?;
    if own > marks.len() {
        return None;
    }
    let incoming = marks.split_off(own);
    let fragment = reader.str()?;
    let range = reader.i64()? as isize..reader.i64()? as isize;
    let mode = reader.u8()?;
    let at = reader.i64()? as isize;
    let allowed: Vec<bool> = reader.rest.iter().map(|&flag| flag != 0).collect();
    if allowed.len() != if mode == 3 { marks.len() } else { 0 } {
        return None;
    }
    let replacement = match mode {
        0 => Replacement::Selection(&incoming),
        1 => Replacement::Characters,
        2 => Replacement::Insertion(&incoming),
        3 => Replacement::Inheriting {
            marks: &incoming,
            at,
            allowed: &allowed,
        },
        _ => return None,
    };
    Some(encode_draft(replace_selection(
        text,
        &marks,
        range,
        fragment,
        replacement,
    )))
}

pub fn fence(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if id == 1 {
            return fix_symbols(input);
        }
        if id == 2 {
            return replace(input);
        }
        let mut reader = Reader { rest: input };
        let text = reader.str()?;
        let languages = reader.languages()?;
        let marks = reader.marks()?;
        if !reader.rest.is_empty() {
            return None;
        }
        Some(encode_draft(fence_for_attributes(text, &marks, &languages)))
    })
}

pub fn message_parts(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let mode = reader.u8()?;
        let (limit, slice) = match mode {
            0 => (reader.len32()?, None),
            1 => {
                let start = reader.len32()?;
                let end = reader.len32()?;
                (0, Some(start..end))
            }
            _ => return None,
        };
        let draft = reader.str()?;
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
        let messages = match slice {
            Some(range) => telegram_message_parts::split_range(draft, range, &marks, &languages)?,
            None => telegram_message_parts::split(draft, &marks, &languages, limit),
        };
        let mut out = Vec::with_capacity(
            16 + messages.languages.len() * 12
                + messages.parts.len() * 16
                + messages.text.len()
                + messages.marks.len() * 13,
        );
        push_u32(&mut out, u32::try_from(messages.languages.len()).ok()?);
        for lang in &messages.languages {
            let b = lang.as_bytes();
            push_u32(&mut out, u32::try_from(b.len()).ok()?);
            out.extend_from_slice(b);
        }
        push_u32(&mut out, u32::try_from(messages.parts.len()).ok()?);
        for part in &messages.parts {
            push_u32(&mut out, u32::try_from(part.source_end).ok()?);
            let slice = &messages.text[part.text.clone()];
            if slice.iter().all(|&u| u < 128) {
                push_u32(&mut out, u32::try_from(slice.len()).ok()?);
                out.extend(slice.iter().map(|&u| u as u8));
            } else {
                let text = String::from_utf16_lossy(slice);
                let tb = text.as_bytes();
                push_u32(&mut out, u32::try_from(tb.len()).ok()?);
                out.extend_from_slice(tb);
            }
            let pmarks = &messages.marks[part.marks.clone()];
            push_u32(&mut out, u32::try_from(pmarks.len()).ok()?);
            for m in pmarks {
                out.push(kind_code(m.kind));
                push_u32(&mut out, u32::try_from(m.start).ok()?);
                push_u32(&mut out, u32::try_from(m.end).ok()?);
                push_u32(&mut out, u32::try_from(m.payload).ok()?);
            }
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn shortcuts_fence_literals_and_malformed_inputs() {
        let handle = answer_id(shortcuts(0, &[])).unwrap();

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
    }

    #[test]
    fn replaced_characters_take_the_marks_of_the_first_one() {
        let mut input = Vec::new();
        push_bytes(&mut input, b"abcd");
        push_u64(&mut input, 1);
        input.push(0);
        for value in [2, 3, 0, 1] {
            push_i64(&mut input, value);
        }
        push_bytes(&mut input, b"xy");
        push_i64(&mut input, 2);
        push_i64(&mut input, 3);
        input.push(1);
        push_i64(&mut input, 0);
        let data = find::<Vec<u8>>(answer_id(fence(2, &input)).unwrap()).unwrap();
        let mut reader = Reader { rest: &data };
        assert_eq!(reader.str(), Some("abxyd"));
        assert_eq!((reader.u64(), reader.u64()), (Some(4), Some(4)));
        assert_eq!(
            reader.marks(),
            Some(vec![Mark {
                kind: Kind::Bold,
                start: 2,
                end: 4,
                payload: 0
            }])
        );
    }

    #[test]
    fn an_edit_inside_a_surrogate_pair_moves_the_marks_behind_it_by_its_length() {
        let mut input = Vec::new();
        push_bytes(&mut input, "a\u{1f600}bc".as_bytes());
        push_u64(&mut input, 1);
        input.push(0);
        for value in [3, 5, 0, 1] {
            push_i64(&mut input, value);
        }
        push_bytes(&mut input, b"xy");
        push_i64(&mut input, 2);
        push_i64(&mut input, 3);
        input.push(1);
        push_i64(&mut input, 0);
        let data = find::<Vec<u8>>(answer_id(fence(2, &input)).unwrap()).unwrap();
        let mut reader = Reader { rest: &data };
        assert_eq!(reader.str(), Some("a\u{fffd}xybc"));
        assert_eq!((reader.u64(), reader.u64()), (Some(4), Some(4)));
        assert_eq!(
            reader.marks(),
            Some(vec![Mark {
                kind: Kind::Bold,
                start: 4,
                end: 6,
                payload: 0
            }])
        );
        assert!(answer_id(fence(2, &input[..input.len() - 1])).is_none());
        input.push(0);
        assert!(answer_id(fence(2, &input)).is_none());
    }

    #[test]
    fn every_built_in_shortcut_expands_in_a_sent_draft() {
        let table = telegram_emoji_glyphs::shortcuts();
        assert!(table.len() > 1100);
        let (aliases, emoji): (Vec<_>, Vec<_>) = table.into_iter().unzip();
        let handle = answer_id(shortcuts(0, &[])).unwrap();
        let mut request = Vec::new();
        push_bytes(&mut request, aliases.join(" ").as_bytes());
        push_u64(&mut request, 0);
        push_u64(&mut request, 0);
        push_u64(&mut request, 0);
        let data = find::<Vec<u8>>(answer_id(expand(handle, &request)).unwrap()).unwrap();
        let mut reader = Reader { rest: &data };
        assert_eq!(reader.str(), Some(emoji.join(" ").as_str()));
    }

    #[test]
    fn undefined_symbols_cross_the_border() {
        let mut request = Vec::new();
        push_u32(&mut request, 4);
        request.extend_from_slice("a\u{270c}".as_bytes());
        push_i64(&mut request, 1);
        push_i64(&mut request, 2);
        let data = find::<Vec<u8>>(answer_id(fence(1, &request)).unwrap()).unwrap();
        let mut reader = Reader { rest: &data };
        assert_eq!(reader.len32(), Some(7));
        assert_eq!(reader.take(7), Some("a\u{270c}\u{fe0f}".as_bytes()));
        assert_eq!((reader.i64(), reader.i64()), (Some(1), Some(3)));
        assert!(reader.rest.is_empty());
        for end in [0, 3, request.len() - 1] {
            assert!(answer_id(fence(1, &request[..end])).is_none());
        }
    }

    #[test]
    fn splits_draft_and_subrange_and_refuses_malformed() {
        let mut req = vec![0u8];
        push_u32(&mut req, 0);
        let text = b"  **bold** and ```swift\ncode```  ";
        push_bytes(&mut req, text);
        push_u64(&mut req, 0);
        push_u64(&mut req, 0);
        let id = answer_id(message_parts(0, &req)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        let mut r = Reader { rest: &data };
        assert_eq!(r.len32(), Some(1));
        let lang_len = r.len32().unwrap();
        assert_eq!(str::from_utf8(r.take(lang_len).unwrap()), Ok("swift"));
        assert_eq!(r.len32(), Some(1));
        assert_eq!(r.len32(), Some(text.len()));
        let text_len = r.len32().unwrap();
        assert_eq!(
            str::from_utf8(r.take(text_len).unwrap()),
            Ok("bold and code")
        );
        assert_eq!(r.len32(), Some(2));
        assert!(answer_id(message_parts(0, &req[..req.len() - 1])).is_none());

        let mut rreq = vec![1u8];
        push_u32(&mut rreq, 2);
        push_u32(&mut rreq, 10);
        push_bytes(&mut rreq, text);
        push_u64(&mut rreq, 0);
        push_u64(&mut rreq, 0);
        let rid = answer_id(message_parts(0, &rreq)).unwrap();
        let rdata = find::<Vec<u8>>(rid).unwrap();
        let mut rr = Reader { rest: &rdata };
        assert_eq!(rr.len32(), Some(0));
        assert_eq!(rr.len32(), Some(1));
        assert_eq!(rr.len32(), Some(10));
        let rlen = rr.len32().unwrap();
        assert_eq!(str::from_utf8(rr.take(rlen).unwrap()), Ok("bold"));
    }
}
