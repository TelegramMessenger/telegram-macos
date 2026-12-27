use loom_bridge::{LoomBridgeAnswer, bytes};
use std::iter::{from_fn, once};
use telegram_message_preview::shorten;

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
        let emojis: Vec<_> = from_fn(|| Some(words.next()?..words.next()?)).collect();
        let short = shorten(str::from_utf8(text).ok()?, lines, &emojis);
        let ends = short
            .removed
            .iter()
            .flat_map(|range| [range.start, range.end]);
        let mut answer = Vec::with_capacity(4 + short.removed.len() * 8);
        for end in once(short.end).chain(ends) {
            answer.extend(u32::try_from(end).ok()?.to_ne_bytes());
        }
        Some(answer)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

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
