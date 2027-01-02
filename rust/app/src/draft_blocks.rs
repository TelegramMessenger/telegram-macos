use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_draft_blocks::{Block, Format, Mark, Style, convert as make_blocks};
use telegram_formulas::article_formulas;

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
}

fn push_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub fn convert(task: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match task {
        0 => blocks(input),
        1 => formulas(input),
        _ => None,
    })
}

fn formulas(input: &[u8]) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    for found in article_formulas(&[std::str::from_utf8(input).ok()?]) {
        for value in [found.range.start, found.range.end, found.latex.start, found.latex.end] {
            push_u64(&mut out, value as u64);
        }
    }
    Some(out)
}

fn blocks(input: &[u8]) -> Option<Vec<u8>> {
        let mut reader = Reader { rest: input };
        let unit_count = reader.len()?;
        let byte_count = unit_count.checked_mul(2)?;
        let unit_bytes = reader.take(byte_count)?;
        let mut units = Vec::with_capacity(unit_count);
        for chunk in unit_bytes.chunks_exact(2) {
            units.push(u16::from_le_bytes([chunk[0], chunk[1]]));
        }
        let mark_count = reader.len()?;
        if mark_count > reader.rest.len() / 25 {
            return None;
        }
        let mut marks = Vec::with_capacity(mark_count);
        for _ in 0..mark_count {
            let kind = reader.u8()?;
            let start = reader.i64()?.clamp(isize::MIN as i64, isize::MAX as i64) as isize;
            let end = reader.i64()?.clamp(isize::MIN as i64, isize::MAX as i64) as isize;
            let key = reader.len()?;
            let format = match kind {
                0 => Format::Style(Style::Bold),
                1 => Format::Style(Style::Italic),
                2 => Format::Style(Style::Underline),
                3 => Format::Style(Style::Strikethrough),
                4 => Format::Style(Style::InlineCode),
                5 => Format::Style(Style::Spoiler),
                6 => Format::Link { equality_key: key },
                7 => Format::Emoji,
                8 => Format::Quote,
                9 => Format::Pre,
                10 => Format::Ignored,
                _ => return None,
            };
            marks.push(Mark { range: start..end, format });
        }
        if !reader.rest.is_empty() {
            return None;
        }
        let draft = make_blocks(&units, &marks);
        let mut out = Vec::with_capacity(16 + draft.blocks.len() * 33 + draft.runs.len() * 33);
        push_u64(&mut out, draft.blocks.len() as u64);
        for block in draft.blocks {
            match block {
                Block::Quote { text, mark, children } => {
                    out.push(0);
                    push_u64(&mut out, text.start as u64);
                    push_u64(&mut out, text.end as u64);
                    push_u64(&mut out, mark as u64);
                    push_u64(&mut out, children.start as u64);
                    push_u64(&mut out, children.end as u64);
                }
                Block::Code { text, mark } => {
                    out.push(1);
                    push_u64(&mut out, text.start as u64);
                    push_u64(&mut out, text.end as u64);
                    push_u64(&mut out, mark as u64);
                }
                Block::Paragraph { text, runs } => {
                    out.push(2);
                    push_u64(&mut out, text.start as u64);
                    push_u64(&mut out, text.end as u64);
                    push_u64(&mut out, runs.start as u64);
                    push_u64(&mut out, runs.end as u64);
                }
            }
        }
        push_u64(&mut out, draft.runs.len() as u64);
        for run in draft.runs {
            let flags = (run.flags & 0x3f)
                | if run.link.is_some() { 0x40 } else { 0 }
                | if run.emoji.is_some() { 0x80 } else { 0 };
            out.push(flags);
            push_u64(&mut out, run.text.start as u64);
            push_u64(&mut out, run.text.end as u64);
            if let Some(link) = run.link {
                push_u64(&mut out, link as u64);
            }
            if let Some(emoji) = run.emoji {
                push_u64(&mut out, emoji.mark as u64);
                push_u64(&mut out, emoji.alt_text.start as u64);
                push_u64(&mut out, emoji.alt_text.end as u64);
            }
        }
        Some(out)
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
    fn blocks_convert_and_refuse_malformed_input() {
        let text: Vec<u16> = "a\nb".encode_utf16().collect();
        let mut input = Vec::new();
        push_u64(&mut input, text.len() as u64);
        for u in text {
            input.extend_from_slice(&u.to_le_bytes());
        }
        push_u64(&mut input, 2);
        input.push(8);
        input.extend_from_slice(&0i64.to_le_bytes());
        input.extend_from_slice(&1i64.to_le_bytes());
        push_u64(&mut input, 0);
        input.push(0);
        input.extend_from_slice(&2i64.to_le_bytes());
        input.extend_from_slice(&3i64.to_le_bytes());
        push_u64(&mut input, 0);

        let id = answer_id(convert(0, &input)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        let mut r = Reader { rest: &data };
        assert_eq!(r.len(), Some(3));
        assert_eq!(r.u8(), Some(0));
        assert_eq!((r.len(), r.len(), r.len(), r.len(), r.len()), (Some(0), Some(1), Some(0), Some(1), Some(2)));
        assert!(answer_id(convert(0, &input[..input.len() - 1])).is_none());
        let mut trailing = input.clone();
        trailing.push(0);
        assert!(answer_id(convert(0, &trailing)).is_none());
        let mut bad = input.clone();
        bad[8 + 6 + 8] = 11;
        assert!(answer_id(convert(0, &bad)).is_none());
        assert!(answer_id(convert(2, &input)).is_none());
    }

    #[test]
    fn formulas_answer_byte_ranges_and_refuse_broken_text() {
        let answer = |text: &str| find::<Vec<u8>>(answer_id(convert(1, text.as_bytes())).unwrap()).unwrap();
        let words = |values: &[u64]| values.iter().flat_map(|v| v.to_le_bytes()).collect::<Vec<u8>>();
        assert_eq!(*answer("é $x^2$ and $$ y $$"), words(&[3, 8, 4, 7, 13, 20, 16, 17]));
        assert!(answer("$5 and $10").is_empty());
        assert!(answer_id(convert(1, &[b'$', 0xff])).is_none());
    }
}
