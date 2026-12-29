use loom_bridge::{LoomBridgeAnswer, border, bytes};
use std::str;
use telegram_emoji_glyphs::{CATEGORIES, panel, sequences};

border! {
    answer telegram_emoji_glyphs_sequences = glyph_sequences;
    answer telegram_emoji_panel = build_panel;
}

fn word(input: &mut &[u8]) -> Option<usize> {
    let (head, rest) = input.split_first_chunk::<4>()?;
    *input = rest;
    Some(u32::from_le_bytes(*head) as usize)
}

fn text<'a>(input: &mut &'a [u8]) -> Option<&'a str> {
    let length = word(input)?;
    let (value, rest) = input.split_at_checked(length)?;
    *input = rest;
    str::from_utf8(value).ok()
}

fn build_panel(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if id != 0 {
            return None;
        }
        let capacity = input.len() / 2;
        let mut categories: [Vec<&str>; CATEGORIES] = Default::default();
        let mut excluded = Vec::new();
        for row in categories.iter_mut().chain([&mut excluded]) {
            let count = word(&mut input)?;
            if count > input.len() / 4 {
                return None;
            }
            row.reserve(count);
            for _ in 0..count {
                row.push(text(&mut input)?);
            }
        }
        let count = word(&mut input)?;
        if count > input.len() / 8 {
            return None;
        }
        let mut inventory = Vec::with_capacity(count);
        for _ in 0..count {
            inventory.push((text(&mut input)?, text(&mut input)?));
        }
        if !input.is_empty() {
            return None;
        }
        let mut output = Vec::with_capacity(capacity);
        for row in panel(&categories, &excluded, &inventory) {
            output.extend_from_slice(&u32::try_from(row.len()).ok()?.to_le_bytes());
            for value in row {
                output.extend_from_slice(&u32::try_from(value.len()).ok()?.to_le_bytes());
                output.extend_from_slice(value.as_bytes());
            }
        }
        Some(output)
    })
}

pub fn glyph_sequences(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if id > 1 {
            return None;
        }
        let skip_skin_tones = id == 1;
        let mut rest = input;
        let mut names = Vec::new();
        while !rest.is_empty() {
            names.push(text(&mut rest)?);
        }
        let result = sequences(&names, skip_skin_tones);
        let mut out = Vec::with_capacity(result.text.len() + result.ends.len().saturating_mul(4));
        let raw = result.text.as_bytes();
        let mut start = 0;
        for end in result.ends {
            if end > start {
                let slice = &raw[start..end];
                let len = u32::try_from(slice.len()).ok()?;
                out.extend_from_slice(&len.to_le_bytes());
                out.extend_from_slice(slice);
            }
            start = end;
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn pack(names: &[&str]) -> Vec<u8> {
        let mut out = Vec::new();
        for name in names {
            out.extend_from_slice(&(name.len() as u32).to_le_bytes());
            out.extend_from_slice(name.as_bytes());
        }
        out
    }

    fn unpack(data: &[u8]) -> Vec<String> {
        let mut rest = data;
        let mut out = Vec::new();
        while !rest.is_empty() {
            let len = u32::from_le_bytes(rest[..4].try_into().unwrap()) as usize;
            out.push(String::from_utf8(rest[4..4 + len].to_vec()).unwrap());
            rest = &rest[4 + len..];
        }
        out
    }

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn panel_matches_the_font_and_rejects_broken_rows() {
        let mut input = 2u32.to_le_bytes().to_vec();
        input.extend(pack(&["❤️", "😀"]));
        input.extend([0; 32]);
        input.extend(2u32.to_le_bytes());
        input.extend(pack(&["❤", "❤", "🇦🇨", "🇦🇨"]));
        let id = answer_id(build_panel(0, &input)).unwrap();
        let mut expected = 1u32.to_le_bytes().to_vec();
        expected.extend(pack(&["❤️"]));
        expected.extend([0; 24]);
        expected.extend(1u32.to_le_bytes());
        expected.extend(pack(&["🇦🇨"]));
        assert_eq!(*find::<Vec<u8>>(id).unwrap(), expected);
        for end in 0..input.len() {
            assert!(answer_id(build_panel(0, &input[..end])).is_none());
        }
        assert!(answer_id(build_panel(1, &input)).is_none());
        assert!(answer_id(build_panel(0, &[255; 40])).is_none());
        input.push(0);
        assert!(answer_id(build_panel(0, &input)).is_none());
        input.pop();
        input[8] = 255;
        assert!(answer_id(build_panel(0, &input)).is_none());
    }

    #[test]
    fn sequences_pack_and_refuse_invalid_input() {
        let input = pack(&["u1F3C3.0.M", "u1F3C3.3.W.u27A1", "bad", ""]);
        let id0 = answer_id(glyph_sequences(0, &input)).unwrap();
        let all = unpack(&find::<Vec<u8>>(id0).unwrap());
        assert_eq!(
            all,
            vec![
                "\u{1F3C3}\u{200D}\u{2642}\u{FE0F}",
                "\u{1F3C3}\u{1F3FD}\u{200D}\u{2640}\u{FE0F}\u{200D}\u{27A1}\u{FE0F}"
            ]
        );
        let id1 = answer_id(glyph_sequences(1, &input)).unwrap();
        let base = unpack(&find::<Vec<u8>>(id1).unwrap());
        assert_eq!(base, vec!["\u{1F3C3}\u{200D}\u{2642}\u{FE0F}"]);
        assert!(answer_id(glyph_sequences(2, &input)).is_none());
        assert!(answer_id(glyph_sequences(0, &[1, 0, 0])).is_none());
        assert!(answer_id(glyph_sequences(0, &[5, 0, 0, 0, b'a'])).is_none());
        assert!(answer_id(glyph_sequences(0, &[1, 0, 0, 0, 0xff])).is_none());
    }
}
