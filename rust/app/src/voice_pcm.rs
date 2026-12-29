#![forbid(unsafe_code)]
use telegram_voice_pcm::{pcm16_bytes, pcm16_samples};

fn samples(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != input.len() / 2 * 2 {
        return false;
    }
    for (dst, sample) in output.chunks_exact_mut(2).zip(pcm16_samples(input)) {
        dst.copy_from_slice(&sample.to_ne_bytes())
    }
    true
}

fn bytes(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (words, []) = input.as_chunks::<2>() else {
        return false;
    };
    if output.len() != input.len() {
        return false;
    }
    let values = words
        .iter()
        .map(|&word| i16::from_ne_bytes(word))
        .collect::<Vec<_>>();
    output.copy_from_slice(&pcm16_bytes(&values));
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exact_pcm16_conversion_and_wire_lengths() {
        let all: Vec<_> = (i16::MIN..=i16::MAX).collect();
        let native: Vec<_> = all.iter().flat_map(|x| x.to_ne_bytes()).collect();
        let little: Vec<_> = all.iter().flat_map(|x| x.to_le_bytes()).collect();
        let mut output = vec![0; native.len()];
        assert!(bytes(0, &native, &mut output));
        assert_eq!(output, little);
        let mut odd = little.clone();
        odd.push(255);
        assert!(samples(0, &odd, &mut output));
        assert_eq!(output, native);
        assert!(!bytes(0, &odd, &mut output));
        assert!(!samples(0, &odd, &mut output[..1]));
        assert!(samples(0, &[255], &mut []));
    }
}

loom_bridge::border! {
    fill telegram_voice_pcm_samples = samples;
    fill telegram_voice_pcm_bytes = bytes;
}
