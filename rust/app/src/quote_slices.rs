use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_quote_slices::project_words;

pub fn project(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if !input.len().is_multiple_of(4) {
            return None;
        }
        let mut words = Vec::with_capacity(input.len() / 4);
        for chunk in input.chunks_exact(4) {
            words.push(u32::from_ne_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]));
        }
        let result = project_words(&words).ok()?;
        let mut out = Vec::with_capacity(result.len().checked_mul(4)?);
        for word in result {
            out.extend_from_slice(&word.to_le_bytes());
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn projects_words_and_refuses_malformed_input() {
        let words: [u32; 9] = [4, 1, 1, 0, 0, 0, 0, 4, 0];
        let mut inp = Vec::with_capacity(words.len() * 4);
        for w in words {
            inp.extend_from_slice(&w.to_ne_bytes());
        }
        let id = answer_id(project(0, &inp)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        let out: Vec<u32> = data
            .chunks_exact(4)
            .map(|c| u32::from_le_bytes([c[0], c[1], c[2], c[3]]))
            .collect();
        assert_eq!(out, vec![1, 1, 3, 0, 1, 0, 0, 3, 0, 0, 0]);
        assert!(answer_id(project(0, &inp[..3])).is_none());
        assert!(answer_id(project(0, &[])).is_none());
    }
}
