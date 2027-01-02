use loom_bridge::{LoomBridgeAnswer, bytes};
use std::str;
use telegram_draft_format::refresh::{Span, refresh as refresh_spans};
use telegram_draft_format::{Command, Kind, Mark, format as format_draft};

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

    fn isize(&mut self) -> Option<isize> {
        Some(self.i64()?.clamp(isize::MIN as i64, isize::MAX as i64) as isize)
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

pub fn format(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input };
        let op = reader.u8()?;
        let command = match op {
            0 => Command::Toggle(kind(reader.u8()?)?),
            1 => {
                let style = reader.u8()?;
                Command::Clear(if style == 255 {
                    None
                } else {
                    Some(kind(style)?)
                })
            }
            2 => {
                let start = reader.isize()?;
                let end = reader.isize()?;
                let flags = reader.u8()?;
                Command::Quote {
                    range: start..end,
                    collapsed: (flags & 1) != 0,
                    keep_selection: (flags & 2) != 0,
                }
            }
            _ => return None,
        };
        let sel_start = reader.isize()?;
        let sel_end = reader.isize()?;
        let text = reader.str()?;
        let mark_count = reader.len()?;
        if mark_count > reader.rest.len() / 25 {
            return None;
        }
        let mut marks = Vec::with_capacity(mark_count);
        for _ in 0..mark_count {
            let k = kind(reader.u8()?)?;
            let start = reader.isize()?;
            let end = reader.isize()?;
            let payload = reader.len()?;
            marks.push(Mark {
                kind: k,
                start,
                end,
                payload,
            });
        }
        if !reader.rest.is_empty() {
            return None;
        }
        let formatted = format_draft(text, &marks, sel_start..sel_end, command);
        let text_bytes = formatted.text.as_bytes();
        let mut out = Vec::with_capacity(32 + text_bytes.len() + formatted.marks.len() * 25);
        push_u64(&mut out, text_bytes.len() as u64);
        out.extend_from_slice(text_bytes);
        push_i64(&mut out, formatted.selection.start as i64);
        push_i64(&mut out, formatted.selection.end as i64);
        push_u64(&mut out, formatted.marks.len() as u64);
        for mark in formatted.marks {
            out.push(kind_code(mark.kind));
            push_i64(&mut out, mark.start as i64);
            push_i64(&mut out, mark.end as i64);
            push_u64(&mut out, mark.payload as u64);
        }
        Some(out)
    })
}

pub fn refresh(unit_count: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(unit_count) = usize::try_from(unit_count) else {
        return false;
    };
    let Some(unit_bytes_len) = unit_count.checked_mul(2) else {
        return false;
    };
    let Some((unit_bytes, rest)) = input.split_at_checked(unit_bytes_len) else {
        return false;
    };
    let mut units = Vec::with_capacity(unit_count);
    for chunk in unit_bytes.chunks_exact(2) {
        units.push(u16::from_ne_bytes([chunk[0], chunk[1]]));
    }
    let mut reader = Reader { rest };
    let Some(quote_count) = reader.len32() else {
        return false;
    };
    if quote_count > reader.rest.len() / 12 {
        return false;
    }
    let mut quotes = Vec::with_capacity(quote_count);
    for _ in 0..quote_count {
        let (Some(start), Some(end), Some(identity)) =
            (reader.len32(), reader.len32(), reader.len32())
        else {
            return false;
        };
        quotes.push(Span {
            range: start..end,
            identity,
        });
    }
    let Some(mention_count) = reader.len32() else {
        return false;
    };
    if mention_count > reader.rest.len() / 12 {
        return false;
    }
    let mut mentions = Vec::with_capacity(mention_count);
    for _ in 0..mention_count {
        let (Some(start), Some(end), Some(identity)) =
            (reader.len32(), reader.len32(), reader.len32())
        else {
            return false;
        };
        mentions.push(Span {
            range: start..end,
            identity,
        });
    }
    let Some(peer_count) = reader.len32() else {
        return false;
    };
    if peer_count > reader.rest.len() / 8 {
        return false;
    }
    let mut peers = Vec::with_capacity(peer_count);
    for _ in 0..peer_count {
        let Some(p) = reader.i64() else {
            return false;
        };
        peers.push(p);
    }
    if !reader.rest.is_empty() {
        return false;
    }
    let Some(refreshed) = refresh_spans(&units, &quotes, &mentions, &peers) else {
        return false;
    };
    let Some(words) = refreshed
        .quotes
        .len()
        .checked_add(refreshed.mentions.len())
        .and_then(|n| n.checked_mul(3))
        .and_then(|n| n.checked_add(2))
    else {
        return false;
    };
    let Some(needed) = words.checked_mul(4) else {
        return false;
    };
    if output.len() < needed {
        return false;
    }
    let mut pos = 0;
    let mut put = |v: usize| -> bool {
        let Ok(w) = u32::try_from(v) else {
            return false;
        };
        output[pos..pos + 4].copy_from_slice(&w.to_ne_bytes());
        pos += 4;
        true
    };
    if !put(refreshed.quotes.len()) {
        return false;
    }
    for span in refreshed.quotes {
        if !put(span.range.start) || !put(span.range.end) || !put(span.identity) {
            return false;
        }
    }
    if !put(refreshed.mentions.len()) {
        return false;
    }
    for span in refreshed.mentions {
        if !put(span.range.start) || !put(span.range.end) || !put(span.identity) {
            return false;
        }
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

    fn push_u32(out: &mut Vec<u8>, value: u32) {
        out.extend_from_slice(&value.to_le_bytes());
    }

    #[test]
    fn formats_and_refreshes_drafts() {
        let mut req = vec![0u8, 11u8];
        push_i64(&mut req, 2);
        push_i64(&mut req, 5);
        push_u64(&mut req, 7);
        req.extend_from_slice(b"ab123cd");
        push_u64(&mut req, 0);
        let id = answer_id(format(0, &req)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        let mut r = Reader { rest: &data };
        assert_eq!(r.str(), Some("ab\n123\ncd"));
        assert_eq!((r.i64(), r.i64()), (Some(3), Some(6)));
        assert_eq!(r.len(), Some(1));
        assert!(answer_id(format(0, &req[..req.len() - 1])).is_none());

        let mut clear = vec![1, 255];
        push_i64(&mut clear, 4);
        push_i64(&mut clear, 10);
        push_u64(&mut clear, 13);
        clear.extend_from_slice(b"one two\nplain");
        push_u64(&mut clear, 1);
        clear.push(11);
        push_i64(&mut clear, 0);
        push_i64(&mut clear, 7);
        push_u64(&mut clear, 1);
        let data = find::<Vec<u8>>(answer_id(format(0, &clear)).unwrap()).unwrap();
        let mut r = Reader { rest: &data };
        assert_eq!(r.str(), Some("one \ntwo\nplain"));
        assert_eq!((r.i64(), r.i64()), (Some(5), Some(11)));
        assert_eq!(r.len(), Some(1));
        assert_eq!(r.u8(), Some(11));
        assert_eq!((r.i64(), r.i64(), r.len()), (Some(0), Some(4), Some(1)));
        assert!(r.rest.is_empty());

        let mut rreq = Vec::new();
        let units: Vec<u16> = "hi bob!".encode_utf16().collect();
        for &u in &units {
            rreq.extend_from_slice(&u.to_ne_bytes());
        }
        push_u32(&mut rreq, 1);
        for v in [3u32, 5, 0] {
            push_u32(&mut rreq, v);
        }
        push_u32(&mut rreq, 1);
        for v in [3u32, 4, 0] {
            push_u32(&mut rreq, v);
        }
        push_u32(&mut rreq, 1);
        push_i64(&mut rreq, 42);
        let mut rout = [0u8; 32];
        assert!(refresh(units.len() as u64, &rreq, &mut rout));
        let words: Vec<u32> = rout
            .chunks_exact(4)
            .map(|c| u32::from_ne_bytes(c.try_into().unwrap()))
            .collect();
        assert_eq!(words, vec![1, 0, 7, 0, 1, 3, 6, 0]);
        assert!(!refresh(units.len() as u64, &rreq, &mut rout[..16]));
    }

    type Plain = (u8, isize, isize, usize);

    fn formatted(
        op: &[u8],
        selection: (i64, i64),
        text: &str,
        marks: &[Plain],
    ) -> (String, (i64, i64), Vec<Plain>) {
        let mut request = op.to_vec();
        push_i64(&mut request, selection.0);
        push_i64(&mut request, selection.1);
        push_u64(&mut request, text.len() as u64);
        request.extend_from_slice(text.as_bytes());
        push_u64(&mut request, marks.len() as u64);
        for &(kind, start, end, payload) in marks {
            request.push(kind);
            push_i64(&mut request, start as i64);
            push_i64(&mut request, end as i64);
            push_u64(&mut request, payload as u64);
        }
        let data = find::<Vec<u8>>(answer_id(format(0, &request)).unwrap()).unwrap();
        let mut reader = Reader { rest: &data };
        let text = reader.str().unwrap().to_owned();
        let selection = (reader.i64().unwrap(), reader.i64().unwrap());
        let marks = (0..reader.len().unwrap())
            .map(|_| {
                (
                    reader.u8().unwrap(),
                    reader.isize().unwrap(),
                    reader.isize().unwrap(),
                    reader.len().unwrap(),
                )
            })
            .collect();
        assert!(reader.rest.is_empty());
        (text, selection, marks)
    }

    #[test]
    fn clear_formatting_only_changes_selected_text() {
        let marks = [(0, 0, 8, 0), (9, 3, 5, 1), (12, 0, 8, 0)];
        let result = formatted(&[1, 255], (1, 7), "abc\u{1f600}def", &marks);
        assert_eq!(
            result,
            (
                "abc\u{1f600}def".to_owned(),
                (1, 7),
                vec![(0, 0, 1, 0), (0, 7, 8, 0), (9, 3, 5, 1), (12, 0, 8, 0)]
            )
        );
    }

    #[test]
    fn remove_link_only_affects_selection_and_keeps_other_styles() {
        let result = formatted(&[1, 6], (2, 4), "abcdef", &[(0, 0, 6, 0), (6, 0, 6, 1)]);
        assert_eq!(result.2, [(0, 0, 6, 0), (6, 0, 2, 1), (6, 4, 6, 1)]);
    }

    #[test]
    fn changing_quote_collapse_keeps_the_selection_and_overlapping_formatting() {
        let text = "A\u{1f469}\u{200d}\u{1f4bb} test B";
        let length = text.encode_utf16().count() as isize;
        let marks = [(11, 0, length, 0), (0, 0, 6, 0), (1, 7, 11, 0)];
        for keep in [false, true] {
            let mut op = vec![2];
            push_i64(&mut op, 1);
            push_i64(&mut op, length as i64 - 1);
            op.push(if keep { 3 } else { 1 });
            let result = formatted(&op, (6, 6), text, &marks);
            assert_eq!(result.0, text);
            assert_eq!(result.1, if keep { (6, 6) } else { (1, length as i64 - 1) });
            assert_eq!(
                result.2,
                [
                    (0, 0, 6, 0),
                    (1, 7, 11, 0),
                    (11, 0, 1, 0),
                    (11, 1, length - 1, 1),
                    (11, length - 1, length, 0)
                ]
            );
        }
    }
}
