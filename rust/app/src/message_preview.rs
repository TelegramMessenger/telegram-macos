use loom_bridge::{LoomBridgeAnswer, bytes};
use std::ops::Range;
use std::str;
use telegram_message_preview::{
    Mark, OwnedItem, OwnedPart, coalesced as coalesce_marks, conceal as conceal_text,
    preview_owned, sorted_marks,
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

    fn i64(&mut self) -> Option<i64> {
        let bytes: [u8; 8] = self.take(8)?.try_into().ok()?;
        Some(i64::from_le_bytes(bytes))
    }

    fn len(&mut self) -> Option<usize> {
        self.u32()?.try_into().ok()
    }

    fn str(&mut self) -> Option<&'a str> {
        let count = self.len()?;
        str::from_utf8(self.take(count)?).ok()
    }

    fn part(&mut self, depth: usize) -> Option<OwnedPart<'a>> {
        if depth > 256 {
            return None;
        }
        match self.u8()? {
            0 => Some(OwnedPart::Text(self.str()?)),
            1 => {
                let file = self.i64()?;
                Some(OwnedPart::Emoji(file, self.str()?))
            }
            2 => Some(OwnedPart::Formula),
            3 => Some(OwnedPart::Spoiler(Box::new(self.part(depth + 1)?))),
            4 => Some(OwnedPart::Concat(self.parts(depth + 1)?)),
            5 => Some(OwnedPart::Blocks(self.parts(depth + 1)?)),
            6 => Some(OwnedPart::First(self.parts(depth + 1)?)),
            7 => {
                let ordered = self.u8()? != 0;
                let count = self.len()?;
                if count > self.rest.len() / 3 {
                    return None;
                }
                let mut items = Vec::with_capacity(count);
                for _ in 0..count {
                    let number = match self.u8()? {
                        0 => None,
                        1 => Some(self.str()?),
                        _ => return None,
                    };
                    let checked = match self.u8()? {
                        0 => None,
                        1 => Some(false),
                        2 => Some(true),
                        _ => return None,
                    };
                    let body = self.part(depth + 1)?;
                    items.push(OwnedItem { number, checked, body });
                }
                Some(OwnedPart::List { ordered, items })
            }
            _ => None,
        }
    }

    fn parts(&mut self, depth: usize) -> Option<Vec<OwnedPart<'a>>> {
        let count = self.len()?;
        if count > self.rest.len() {
            return None;
        }
        let mut parts = Vec::with_capacity(count);
        for _ in 0..count {
            parts.push(self.part(depth)?);
        }
        Some(parts)
    }
}

fn push_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_i64(out: &mut Vec<u8>, value: i64) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub fn page_preview(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let flags = reader.u8()?;
        let blocks = reader.parts(0)?;
        if !reader.rest.is_empty() {
            return None;
        }
        let result = preview_owned(&blocks, (flags & 1) != 0, (flags & 2) != 0);
        let bytes = result.text.as_bytes();
        let mut out = Vec::with_capacity(8 + bytes.len() + result.emoji.len() * 16);
        push_u32(&mut out, u32::try_from(bytes.len()).ok()?);
        out.extend_from_slice(bytes);
        push_u32(&mut out, u32::try_from(result.emoji.len()).ok()?);
        for emoji in result.emoji {
            push_u32(&mut out, u32::try_from(emoji.range.start).ok()?);
            push_u32(&mut out, u32::try_from(emoji.range.end).ok()?);
            push_i64(&mut out, emoji.file);
        }
        Some(out)
    })
}

pub fn conceal(range_count: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(count) = usize::try_from(range_count) else {
        return false;
    };
    let Some(range_bytes) = count.checked_mul(16) else {
        return false;
    };
    if input.len() < range_bytes {
        return false;
    }
    let Ok(text) = str::from_utf8(&input[range_bytes..]) else {
        return false;
    };
    let units = if count == 0 {
        let Some(sorted) = sorted_marks(text) else {
            return false;
        };
        sorted.encode_utf16().collect()
    } else {
        let mut ranges = Vec::with_capacity(count);
        for chunk in input[..range_bytes].chunks_exact(16) {
            let start = i64::from_ne_bytes(chunk[0..8].try_into().unwrap());
            let end = i64::from_ne_bytes(chunk[8..16].try_into().unwrap());
            ranges.push(Range { start, end });
        }
        let hidden = conceal_text(text, &ranges);
        match String::from_utf16(&hidden)
            .ok()
            .and_then(|s| sorted_marks(&s))
        {
            Some(sorted) => sorted.encode_utf16().collect(),
            None => hidden,
        }
    };
    let Some(needed) = units.len().checked_mul(2) else {
        return false;
    };
    if output.len() != needed {
        return false;
    }
    for (dst, unit) in output.chunks_exact_mut(2).zip(units) {
        dst.copy_from_slice(&unit.to_ne_bytes());
    }
    true
}

pub fn coalesced(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.len().is_multiple_of(16) || output.len() < 4 {
        return false;
    }
    let count = input.len() / 16;
    let mut marks = Vec::with_capacity(count);
    for chunk in input.chunks_exact(16) {
        let start = u32::from_ne_bytes(chunk[0..4].try_into().unwrap()) as usize;
        let end = u32::from_ne_bytes(chunk[4..8].try_into().unwrap()) as usize;
        let style = u32::from_ne_bytes(chunk[8..12].try_into().unwrap());
        let emoji = u32::from_ne_bytes(chunk[12..16].try_into().unwrap()) != 0;
        marks.push(Mark { range: start..end, style, emoji });
    }
    let result = coalesce_marks(marks);
    let Some(needed) = result.len().checked_mul(16).and_then(|n| n.checked_add(4)) else {
        return false;
    };
    if output.len() < needed {
        return false;
    }
    let Ok(out_count) = u32::try_from(result.len()) else {
        return false;
    };
    output[0..4].copy_from_slice(&out_count.to_ne_bytes());
    for (i, mark) in result.iter().enumerate() {
        let base = 4 + i * 16;
        let (Ok(start), Ok(end)) = (u32::try_from(mark.range.start), u32::try_from(mark.range.end)) else {
            return false;
        };
        output[base..base + 4].copy_from_slice(&start.to_ne_bytes());
        output[base + 4..base + 8].copy_from_slice(&end.to_ne_bytes());
        output[base + 8..base + 12].copy_from_slice(&mark.style.to_ne_bytes());
        output[base + 12..base + 16].copy_from_slice(&u32::from(mark.emoji).to_ne_bytes());
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn preview_conceal_and_coalesce_work() {
        let mut req = vec![3u8];
        push_u32(&mut req, 1);
        req.push(4);
        push_u32(&mut req, 2);
        req.push(0);
        push_u32(&mut req, 5);
        req.extend_from_slice(b"Code ");
        req.push(3);
        req.push(0);
        push_u32(&mut req, 4);
        req.extend_from_slice(b"1234");
        let id = answer_id(page_preview(0, &req)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        let mut r = Reader { rest: &data };
        let preview = r.str().unwrap();
        assert!(preview.starts_with("Code "));
        assert_eq!(preview.encode_utf16().count(), 9);
        assert_eq!(r.len(), Some(0));
        assert!(answer_id(page_preview(0, &req[..req.len() - 1])).is_none());

        let mut creq = Vec::new();
        creq.extend_from_slice(&0i64.to_ne_bytes());
        creq.extend_from_slice(&4i64.to_ne_bytes());
        creq.extend_from_slice(b"1234");
        let mut cout = [0u8; 8];
        assert!(conceal(1, &creq, &mut cout));
        assert!(!conceal(1, &creq, &mut cout[..6]));

        let marks = format!("x{}{}z", "\u{301}".repeat(40), "\u{323}".repeat(40));
        let sorted = format!("x{}{}z", "\u{323}".repeat(40), "\u{301}".repeat(40));
        let shown =
            |text: &str| -> Vec<u8> { text.encode_utf16().flat_map(u16::to_ne_bytes).collect() };
        let mut out = vec![0; shown(&marks).len()];
        assert!(conceal(0, marks.as_bytes(), &mut out));
        assert_eq!(out, shown(&sorted));
        assert!(!conceal(0, sorted.as_bytes(), &mut out));
        assert!(!conceal(0, "простой текст".as_bytes(), &mut [0; 26]));
        let head = [0i64, 1].map(i64::to_ne_bytes).concat();
        assert!(conceal(1, &[&head, marks.as_bytes()].concat(), &mut out));
        assert_eq!(out[2..], shown(&sorted)[2..]);

        let mut mreq = Vec::new();
        for w in [0u32, 3, 1, 0, 3, 6, 1, 0] {
            mreq.extend_from_slice(&w.to_ne_bytes());
        }
        let mut mout = [0u8; 4 + 32];
        assert!(coalesced(0, &mreq, &mut mout));
        assert_eq!(u32::from_ne_bytes(mout[0..4].try_into().unwrap()), 1);
        assert_eq!(u32::from_ne_bytes(mout[4..8].try_into().unwrap()), 0);
        assert_eq!(u32::from_ne_bytes(mout[8..12].try_into().unwrap()), 6);
    }
}

pub fn cut(emojis: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let head = usize::try_from(emojis)
            .ok()?
            .checked_mul(8)?
            .checked_add(4)?;
        let (head, text) = input.split_at_checked(head)?;
        let mut words = head
            .as_chunks()
            .0
            .iter()
            .map(|word| u32::from_ne_bytes(*word) as usize);
        let lines = words.next()?;
        let emojis: Vec<_> = std::iter::from_fn(|| Some(words.next()?..words.next()?)).collect();
        let short = telegram_message_preview::shorten(str::from_utf8(text).ok()?, lines, &emojis);
        let ends = short
            .removed
            .iter()
            .flat_map(|range| [range.start, range.end]);
        let mut answer = Vec::with_capacity(4 + short.removed.len() * 8);
        for end in std::iter::once(short.end).chain(ends) {
            answer.extend(u32::try_from(end).ok()?.to_ne_bytes());
        }
        Some(answer)
    })
}

#[cfg(test)]
mod cut_tests {
    use super::*;
    use loom_bridge::find;
    use std::iter::once;

    fn given(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        find::<Vec<u8>>(id).map(|bytes| bytes.to_vec())
    }

    fn numbers(lines: u32, emojis: &[[u32; 2]], text: &str) -> Vec<u32> {
        let words = once(lines).chain(emojis.iter().flatten().copied());
        let input: Vec<u8> = words
            .flat_map(u32::to_ne_bytes)
            .chain(text.bytes())
            .collect();
        let answer = given(cut(emojis.len() as u64, &input)).unwrap();
        answer
            .as_chunks()
            .0
            .iter()
            .map(|word| u32::from_ne_bytes(*word))
            .collect()
    }

    #[test]
    fn a_preview_ends_after_its_lines_and_loses_surplus_marks() {
        let marked = format!("a{}{}", "\u{301}".repeat(6), "b".repeat(1000));
        assert_eq!(numbers(1, &[], &marked), [406, 5, 7]);
        assert_eq!(numbers(2, &[], &marked), [806, 5, 7]);
        assert_eq!(numbers(1, &[[0, 7]], &marked), [406]);
        assert_eq!(numbers(1, &[[9, 11], [404, 409]], &marked), [409, 5, 7]);
        assert_eq!(numbers(1, &[], ""), [0]);
    }

    #[test]
    fn broken_input_is_refused() {
        assert!(given(cut(0, &[1, 0, 0])).is_none());
        assert!(given(cut(1, &[1, 0, 0, 0, 0, 0, 0, 0])).is_none());
        assert!(given(cut(u64::MAX, &[1, 0, 0, 0])).is_none());
        assert!(given(cut(0, &[1, 0, 0, 0, 0xff])).is_none());
    }
}
