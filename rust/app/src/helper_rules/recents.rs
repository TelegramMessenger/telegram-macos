#![forbid(unsafe_code)]

use std::collections::{HashMap, HashSet};
use telegram_emoji_glyphs::key;

fn text<'a>(input: &mut &'a [u8]) -> Option<&'a str> {
    let (length, data) = input.split_first_chunk::<4>()?;
    let (value, rest) = data.split_at_checked(u32::from_le_bytes(*length) as usize)?;
    *input = rest;
    std::str::from_utf8(value).ok()
}

pub(crate) fn merge(input: &[u8]) -> Option<Vec<u8>> {
    let (&kind, input) = input.split_first()?;
    if kind == 1 {
        let (ids, extra) = input.as_chunks::<12>();
        if !extra.is_empty() {
            return None;
        }
        let mut seen = HashSet::new();
        let mut output = Vec::new();
        for (index, id) in ids.iter().enumerate() {
            if seen.insert(id) {
                output.extend(u32::try_from(index).ok()?.to_le_bytes());
                if seen.len() == 32 {
                    break;
                }
            }
        }
        return Some(output);
    }
    if kind != 0 {
        return None;
    }
    let (used, mut data) = input.split_first_chunk::<4>()?;
    let used = u32::from_le_bytes(*used);
    let mut positions = HashMap::new();
    let mut order = Vec::new();
    for index in 0..used {
        let (&valid @ 0..=1, rest) = data.split_first()? else {
            return None;
        };
        data = rest;
        let position = positions.entry(key(text(&mut data)?)).or_insert_with(|| {
            order.push(None);
            order.len() - 1
        });
        order[*position] = (valid == 1).then_some(index);
    }
    positions.retain(|_, position| order[*position].is_some());
    let limit = if positions.is_empty() { usize::MAX } else { 35 };
    let mut index = used;
    while !data.is_empty() {
        let emoji = text(&mut data)?;
        if positions.len() < limit && positions.insert(key(emoji), order.len()).is_none() {
            order.push(Some(index));
        }
        index = index.checked_add(1)?;
    }
    Some(
        order
            .into_iter()
            .flatten()
            .take(limit)
            .flat_map(u32::to_le_bytes)
            .collect(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn put(input: &mut Vec<u8>, emoji: &str) {
        input.extend((emoji.len() as u32).to_le_bytes());
        input.extend(emoji.as_bytes());
    }

    #[test]
    fn first_position_uses_last_form_and_invalid_updates_keep_the_old_position() {
        let mut input = vec![0];
        input.extend(4u32.to_le_bytes());
        for (valid, emoji) in [(1, "❤"), (1, "👍🏽"), (1, "❤️"), (0, "👍")] {
            input.push(valid);
            put(&mut input, emoji);
        }
        for emoji in ["🦆", "👍", "❤", "👍🏽", "🦆"] {
            put(&mut input, emoji);
        }
        assert_eq!(
            merge(&input).unwrap(),
            [2u32, 1, 4, 5].map(u32::to_le_bytes).as_flattened()
        );
        input.pop();
        assert_eq!(merge(&input), None);
    }

    #[test]
    fn old_records_are_not_truncated_until_a_valid_emoji_is_used() {
        for valid in [false, true] {
            let mut input = vec![0];
            input.extend(1u32.to_le_bytes());
            input.push(u8::from(valid));
            put(&mut input, "❤");
            for index in 0..50 {
                put(&mut input, &index.to_string());
            }
            let expected = if valid { 0..35u32 } else { 1..51u32 };
            assert_eq!(
                merge(&input).unwrap(),
                expected.flat_map(u32::to_le_bytes).collect::<Vec<_>>()
            );
        }
    }

    #[test]
    fn animated_ids_include_the_namespace_and_all_64_bits() {
        let mut input = vec![1];
        for (namespace, id) in [(0i32, 1i64), (1, 1), (0, (1 << 44) + 1), (0, 1)] {
            input.extend(namespace.to_le_bytes());
            input.extend(id.to_le_bytes());
        }
        for id in 2..50i64 {
            input.extend(0i32.to_le_bytes());
            input.extend(id.to_le_bytes());
        }
        let expected = (0..33u32)
            .filter(|i| *i != 3)
            .flat_map(u32::to_le_bytes)
            .collect::<Vec<_>>();
        assert_eq!(merge(&input), Some(expected));
        input.pop();
        assert_eq!(merge(&input), None);
    }
}
