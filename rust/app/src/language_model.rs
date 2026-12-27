use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_language_model::{LANGUAGES, Sample, hypotheses_into, sentences as split_sentences};

pub fn codes(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(LANGUAGES.join(" ").into_bytes()))
}

pub fn sentences(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let text = std::str::from_utf8(input).ok()?;
        let ranges = split_sentences(text);
        let mut out = Vec::with_capacity(ranges.len() * 8);
        for range in ranges {
            out.extend_from_slice(&(range.end as u64).to_le_bytes());
        }
        Some(out)
    })
}

pub fn hypotheses(flags: u64, input: &[u8], output: &mut [u8]) -> bool {
    if flags > 1 {
        return false;
    }
    let Ok(text) = std::str::from_utf8(input) else {
        return false;
    };
    let (slots, []) = output.as_chunks_mut::<16>() else {
        return false;
    };
    let limit = slots.len().min(LANGUAGES.len());
    if limit == 0 {
        return true;
    }
    let sample = if flags == 1 {
        Sample::Simple(text)
    } else {
        Sample::NormalizedLowercase(text)
    };
    let mut results = [(0usize, 0.0f64); LANGUAGES.len()];
    let count = hypotheses_into(sample, &mut results[..limit]);
    for (slot, &(index, value)) in slots.iter_mut().zip(&results[..count]) {
        slot[..8].copy_from_slice(&(index as u64).to_ne_bytes());
        slot[8..].copy_from_slice(&value.to_bits().to_ne_bytes());
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adapter_scores_text_and_refuses_invalid_input() {
        assert_eq!(sentences(0, &[0xff]), bytes(|| None));

        let mut out = [0u8; 32];
        assert!(hypotheses(1, "Hi, how are you today? See you tomorrow evening.".as_bytes(), &mut out));
        let index = u64::from_ne_bytes(out[0..8].try_into().unwrap()) as usize;
        let score = f64::from_bits(u64::from_ne_bytes(out[8..16].try_into().unwrap()));
        assert_eq!(LANGUAGES[index], "en");
        assert!(score >= 0.9);

        assert!(!hypotheses(2, b"hello", &mut out));
        assert!(!hypotheses(1, &[0xff], &mut out));
        assert!(!hypotheses(1, b"hello", &mut [0u8; 15]));
    }
}
