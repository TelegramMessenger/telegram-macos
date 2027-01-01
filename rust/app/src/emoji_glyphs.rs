use loom_bridge::{LoomBridgeAnswer, border, bytes};
use std::str;
use telegram_emoji_glyphs::{
    BUNDLED_VERSION, CATEGORIES, bundled, fingerprint, key, panel, spellings, split, validate,
};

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

fn counted<'a>(input: &mut &'a [u8]) -> Option<Vec<&'a str>> {
    let count = word(input)?;
    if count > input.len() / 4 {
        return None;
    }
    (0..count).map(|_| text(input)).collect()
}

fn put(output: &mut Vec<u8>, value: &str) -> Option<()> {
    output.extend_from_slice(&u32::try_from(value.len()).ok()?.to_le_bytes());
    output.extend_from_slice(value.as_bytes());
    Some(())
}

fn put_list<T: AsRef<str>>(output: &mut Vec<u8>, values: &[T]) -> Option<()> {
    output.extend_from_slice(&u32::try_from(values.len()).ok()?.to_le_bytes());
    values
        .iter()
        .try_for_each(|value| put(output, value.as_ref()))
}

fn ordering<'a>(input: &mut &'a [u8]) -> Option<(Vec<&'a str>, &'a str)> {
    let rows = counted(input)?;
    Some((rows, text(input)?))
}

fn build_panel(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let capacity = input.len() / 2;
        let (rows, excluded) = ordering(&mut input)?;
        let categories: Vec<_> = rows.iter().map(|row| split(row)).collect();
        let excluded = split(excluded);
        if id != 0 {
            if !input.is_empty() {
                return None;
            }
            return match id {
                1 => Some(fingerprint(&categories, &excluded).into_bytes()),
                2 => validate(&categories, &excluded).ok().map(|()| vec![1]),
                _ => None,
            };
        }
        let categories: [Vec<&str>; CATEGORIES] = categories.try_into().ok()?;
        let values = counted(&mut input)?;
        if !input.is_empty() {
            return None;
        }
        let keys: Vec<_> = values.iter().map(|value| key(value)).collect();
        let inventory: Vec<_> = keys
            .iter()
            .map(AsRef::as_ref)
            .zip(values.iter().copied())
            .collect();
        let mut output = Vec::with_capacity(capacity);
        for row in panel(&categories, &excluded, &inventory) {
            put_list(&mut output, &row)?;
        }
        Some(output)
    })
}

pub fn glyph_sequences(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut output = Vec::new();
        if id == 2 {
            if !input.is_empty() {
                return None;
            }
            let (rows, excluded) = bundled();
            output.extend_from_slice(&BUNDLED_VERSION.to_le_bytes());
            put_list(&mut output, &rows)?;
            put(&mut output, excluded)?;
            return Some(output);
        }
        if id > 2 {
            return None;
        }
        let (rows, _) = ordering(&mut input)?;
        let mut names = Vec::new();
        while !input.is_empty() {
            names.push(text(&mut input)?);
        }
        for group in spellings(&rows, &names, id == 1) {
            put_list(&mut output, &group)?;
        }
        Some(output)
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

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    fn ordering_input(rows: &[&str], excluded: &str) -> Vec<u8> {
        let mut out = (rows.len() as u32).to_le_bytes().to_vec();
        out.extend(pack(rows));
        out.extend(pack(&[excluded]));
        out
    }

    fn answered(answer: LoomBridgeAnswer) -> Vec<u8> {
        find::<Vec<u8>>(answer_id(answer).unwrap())
            .unwrap()
            .to_vec()
    }

    #[test]
    fn panel_matches_the_font_and_rejects_broken_rows() {
        let mut input = ordering_input(&["❤️ 😀", "", "", "", "", "", "", ""], "");
        input.extend(2u32.to_le_bytes());
        input.extend(pack(&["❤", "🇦🇨"]));
        let mut expected = 1u32.to_le_bytes().to_vec();
        expected.extend(pack(&["❤️"]));
        expected.extend([0; 24]);
        expected.extend(1u32.to_le_bytes());
        expected.extend(pack(&["🇦🇨"]));
        assert_eq!(answered(build_panel(0, &input)), expected);
        for end in 0..input.len() {
            assert!(answer_id(build_panel(0, &input[..end])).is_none());
        }
        assert!(answer_id(build_panel(1, &input)).is_none());
        assert!(answer_id(build_panel(3, &input)).is_none());
        assert!(answer_id(build_panel(0, &[255; 40])).is_none());
        input.push(0);
        assert!(answer_id(build_panel(0, &input)).is_none());
        let seven = ordering_input(&[""; 7], "");
        assert!(answer_id(build_panel(0, &seven)).is_none());
        assert!(answer_id(build_panel(2, &seven)).is_none());
        let valid = ordering_input(&["😀", "", "", "", "", "", "", ""], "");
        assert_eq!(answered(build_panel(2, &valid)), [1]);
        assert_eq!(answered(build_panel(1, &valid)).len(), 16);
    }

    #[test]
    fn bundled_ordering_and_spellings_cross_the_border() {
        let record = answered(glyph_sequences(2, &[]));
        assert_eq!(record[..4], BUNDLED_VERSION.to_le_bytes());
        let mut rest = &record[4..];
        let (rows, excluded) = ordering(&mut rest).unwrap();
        assert!(rest.is_empty());
        assert_eq!((rows, excluded), bundled());
        let mut input = ordering_input(&["❤️", "", "", "", "", "", "", ""], "");
        input.extend(pack(&["u2764"]));
        let groups = answered(glyph_sequences(1, &input));
        let mut rest = groups.as_slice();
        assert_eq!(counted(&mut rest).unwrap(), ["❤️"]);
        assert!(answer_id(glyph_sequences(3, &input)).is_none());
        assert!(answer_id(glyph_sequences(2, &input)).is_none());
        for end in [0, 3, input.len() - 1] {
            assert!(answer_id(glyph_sequences(0, &input[..end])).is_none());
        }
        input.extend([1, 0, 0, 0, 0xff]);
        assert!(answer_id(glyph_sequences(0, &input)).is_none());
    }
}
