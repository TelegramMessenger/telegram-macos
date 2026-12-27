use loom_bridge::{LoomBridgeAnswer, border, bytes};
use std::str;
use telegram_emoji_glyphs::sequences;

border! {
    answer telegram_emoji_glyphs_sequences = glyph_sequences;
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
            let (head, tail) = rest.split_at_checked(4)?;
            let len = usize::try_from(u32::from_le_bytes(head.try_into().ok()?)).ok()?;
            let (raw, next) = tail.split_at_checked(len)?;
            names.push(str::from_utf8(raw).ok()?);
            rest = next;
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
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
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
