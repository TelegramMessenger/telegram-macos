fn profile_small(length: u32, input: &[u8], output: &mut [u8]) -> bool {
    let count = input.len() / 16;
    let mut layers = [[0u32; 4]; 16];
    let mut cuts = [0u32; 34];
    cuts[1] = length;
    for (i, chunk) in input.chunks_exact(16).enumerate() {
        let row = &mut layers[i];
        for (word, field) in row.iter_mut().zip(chunk.chunks_exact(4)) {
            *word = u32::from_ne_bytes(field.try_into().unwrap());
        }
        if row[0] > length || row[1] > length || row[2] > 9 || (matches!(row[2], 1 | 6..=9) && row[3] == 0) {
            return false;
        }
        cuts[2 + 2 * i..4 + 2 * i].copy_from_slice(&row[..2]);
    }
    let cuts = &mut cuts[..2 + count * 2];
    cuts.sort_unstable();
    let mut written = 0usize;
    for ends in cuts.windows(2).filter(|ends| ends[0] < ends[1]) {
        let mut row = [ends[0], ends[1], 0, 0, 0, 0, 0, 0];
        for layer in &layers[..count] {
            if layer[0] <= ends[0] && ends[1] <= layer[1] {
                match layer[2] {
                    1 => row[2] = layer[3],
                    2..=5 => row[3] |= 1 << (layer[2] - 2),
                    6..=9 => row[layer[2] as usize - 2] = layer[3],
                    _ => {}
                }
            }
        }
        let offset = 4 + written * 32;
        if row[2] == 0 || output.len() < offset + 32 {
            return false;
        }
        for (word, dst) in row.into_iter().zip(output[offset..offset + 32].chunks_exact_mut(4)) {
            dst.copy_from_slice(&word.to_ne_bytes());
        }
        written += 1;
    }
    if output.len() < 4 {
        return false;
    }
    output[..4].copy_from_slice(&(written as u32).to_ne_bytes());
    true
}

pub fn profile_pieces(length: u64, input: &[u8], output: &mut [u8]) -> bool {
    use telegram_text_runs::segments::{Format, Layer, pieces};
    let Ok(length) = u32::try_from(length).map(|n| n as usize) else {
        return false;
    };
    if !input.len().is_multiple_of(16) {
        return false;
    }
    if input.len() <= 16 * 16 {
        return profile_small(length as u32, input, output);
    }
    let mut layers = Vec::with_capacity(input.len() / 16);
    for chunk in input.chunks_exact(16) {
        let word = |offset: usize| u32::from_ne_bytes(chunk[offset..offset + 4].try_into().unwrap());
        let lower = word(0) as usize;
        let upper = word(4) as usize;
        let key = word(12);
        if lower > length || upper > length {
            return false;
        }
        let format = match word(8) {
            0 => Format::Boundary,
            1 if key != 0 => Format::Base { face_and_ink: key, strike: false, underline: false, link: None },
            2 => Format::Strike,
            3 => Format::Underline,
            4 => Format::Spoiler,
            5 => Format::Monospace,
            6 if key != 0 => Format::Link(key),
            7 if key != 0 => Format::Sticker(Some(key)),
            8 if key != 0 => Format::Quote(key),
            9 if key != 0 => Format::Language(key),
            _ => return false,
        };
        layers.push(Layer { range: lower..upper, format });
    }
    let result = pieces(length, &layers);
    let Some(needed) = result.len().checked_mul(32).and_then(|n| n.checked_add(4)) else {
        return false;
    };
    if output.len() < needed || result.len() > u32::MAX as usize || result.iter().any(|piece| piece.style.face_and_ink == 0) {
        return false;
    }
    output[..4].copy_from_slice(&(result.len() as u32).to_ne_bytes());
    for (piece, dst) in result.into_iter().zip(output[4..needed].chunks_exact_mut(32)) {
        let style = piece.style;
        let flags = u32::from(style.strike) | (u32::from(style.underline) << 1) | (u32::from(style.spoiler) << 2) | (u32::from(style.monospace) << 3);
        for (word, field) in [
            piece.range.start as u32, piece.range.end as u32, style.face_and_ink, flags,
            style.link.unwrap_or(0), style.sticker.unwrap_or(0), style.quote.unwrap_or(0), style.language.unwrap_or(0),
        ].into_iter().zip(dst.chunks_exact_mut(4)) {
            field.copy_from_slice(&word.to_ne_bytes());
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profile_pieces_preserve_owner_flags_and_last_payloads() {
        let mut state = 0x9e37_79b9u32;
        let mut pick = |n: u32| {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 8) % n
        };
        for _ in 0..15_000 {
            let length = pick(160) + 1;
            let mut layers = Vec::new();
            let mut begin = 0;
            while begin < length {
                let end = (begin + pick(15) + 1).min(length);
                layers.push([begin, end, 1, layers.len() as u32 + 1]);
                begin = end;
            }
            for index in 0..pick(80) {
                let kind = [0, 2, 3, 4, 5, 6, 7, 8, 9][pick(9) as usize];
                layers.push([pick(length + 1), pick(length + 1), kind, index + 1]);
            }
            let input: Vec<_> = layers.iter().flatten().flat_map(|v| v.to_ne_bytes()).collect();
            let mut output = vec![0u8; 4 + (layers.len() * 2 + 1) * 32];
            assert!(profile_pieces(length.into(), &input, &mut output));
            let word = |bytes: &[u8]| u32::from_ne_bytes(bytes.try_into().unwrap());
            let mut cuts = vec![0, length];
            for layer in &layers {
                cuts.extend_from_slice(&layer[..2]);
            }
            cuts.sort_unstable();
            cuts.dedup();
            assert_eq!(word(&output[..4]) as usize, cuts.len() - 1);
            for (bounds, bytes) in cuts.windows(2).zip(output[4..].chunks_exact(32)) {
                let covering = |layer: &&[u32; 4]| layer[0] <= bounds[0] && layer[1] >= bounds[1];
                let key = |kind| layers.iter().filter(covering).rfind(|l| l[2] == kind).map_or(0, |l| l[3]);
                let flag = |kind| u32::from(layers.iter().filter(covering).any(|l| l[2] == kind));
                let expected = [bounds[0], bounds[1], key(1), flag(2) | flag(3) << 1 | flag(4) << 2 | flag(5) << 3, key(6), key(7), key(8), key(9)];
                let actual: Vec<_> = bytes.chunks_exact(4).map(word).collect();
                assert_eq!(actual, expected);
            }
        }
        let mut out = [0u8; 36];
        assert!(!profile_pieces(4, &[0; 15], &mut out));
        assert!(!profile_pieces(4, &[], &mut out));
        assert!(!profile_pieces(4, &[255; 16], &mut out));
        assert!(!profile_pieces(u64::MAX, &[], &mut out));
    }

}
