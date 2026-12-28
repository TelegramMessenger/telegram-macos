use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use video_captions::{
    AudioWindow, CaptionWord, Chunks, Pcm, PcmBlock, cut_ne_bytes, cut_window, kept, line_phrases, recognized_range,
};

fn read_words<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    let array: &[[u8; 8]; N] = chunks.try_into().ok()?;
    Some(array.map(u64::from_ne_bytes))
}

fn write_words(output: &mut [u8], values: &[u64]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() != values.len() {
        return false;
    }
    for (place, &value) in chunks.iter_mut().zip(values) {
        *place = value.to_ne_bytes();
    }
    true
}

fn window(kind: u64, input: &[u8], output: &mut [u8]) -> bool {
    let result = match kind {
        0 => {
            let Some([lower, upper, has_origin, origin]) = read_words::<4>(input) else {
                return false;
            };
            AudioWindow::new(
                f64::from_bits(lower)..f64::from_bits(upper),
                (has_origin != 0).then(|| f64::from_bits(origin)),
            )
        }
        1 => {
            let Some([lower, upper, origin, seg_start, seg_end]) = read_words::<5>(input) else {
                return false;
            };
            AudioWindow::new(f64::from_bits(lower)..f64::from_bits(upper), Some(f64::from_bits(origin)))
                .and_then(|w| w.segment(f64::from_bits(seg_start), f64::from_bits(seg_end)))
        }
        _ => return false,
    };
    let Some(w) = result else {
        return false;
    };
    let range = w.range();
    let samples = w.sample_range();
    write_words(
        output,
        &[
            range.start.to_bits(),
            range.end.to_bits(),
            w.origin().to_bits(),
            samples.start as u64,
            samples.end as u64,
        ],
    )
}

type KeptPcm = Mutex<(Pcm, Vec<f32>)>;

fn pcm_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || match id {
            0 => {
                let [has_window, lower, upper, origin] = read_words::<4>(input)?;
                let pcm = if has_window != 0 {
                    let window =
                        AudioWindow::new(f64::from_bits(lower)..f64::from_bits(upper), Some(f64::from_bits(origin)))?;
                    Pcm::new(Some(&window))
                } else {
                    Pcm::new(None)
                };
                Some(Mutex::new((pcm, Vec::<f32>::new())))
            }
            _ => {
                if !input.is_empty() {
                    return None;
                }
                let kept = find::<KeptPcm>(id)?;
                let guard = kept.lock().ok()?;
                Some(Mutex::new((guard.0.clone(), Vec::<f32>::new())))
            }
        },
    )
}

fn pcm_mix(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((header, data)) = input.split_first_chunk::<48>() else {
        return false;
    };
    let Some([channels, sample_count, sample_rate, pts, start, total_samples]) = read_words::<6>(header) else {
        return false;
    };
    let (Ok(channels), Ok(sample_count), Ok(sample_rate), Ok(total_samples)) = (
        usize::try_from(channels),
        usize::try_from(sample_count),
        u32::try_from(sample_rate),
        usize::try_from(total_samples),
    ) else {
        return false;
    };
    let (out_chunks, []) = output.as_chunks_mut::<4>() else {
        return false;
    };
    if out_chunks.len() < 2 {
        return false;
    }
    let Some(kept) = find::<KeptPcm>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let (pcm, scratch) = &mut *state;
    let block = PcmBlock {
        data,
        channels,
        sample_count,
        sample_rate,
        pts: f64::from_bits(pts),
    };
    let Some((start_at, written)) = pcm.mix_slice(block, f64::from_bits(start), total_samples, scratch) else {
        return false;
    };
    if 2 + written > out_chunks.len() {
        return false;
    }
    out_chunks[0] = (start_at as u32).to_ne_bytes();
    out_chunks[1] = (written as u32).to_ne_bytes();
    for (dst, &value) in out_chunks[2..2 + written].iter_mut().zip(&scratch[..written]) {
        *dst = value.to_ne_bytes();
    }
    true
}

fn chunks_query(kind: u64, input: &[u8], output: &mut [u8]) -> bool {
    match kind {
        0 => {
            let Some([duration]) = read_words::<1>(input) else {
                return false;
            };
            let chunks = Chunks::new(f64::from_bits(duration));
            write_words(output, &[chunks.duration().to_bits(), chunks.count() as u64])
        }
        1 => {
            let Some([duration, time]) = read_words::<2>(input) else {
                return false;
            };
            let chunks = Chunks::new(f64::from_bits(duration));
            write_words(output, &[chunks.index(f64::from_bits(time)) as u64])
        }
        2 => {
            let Some([duration, index]) = read_words::<2>(input) else {
                return false;
            };
            let chunks = Chunks::new(f64::from_bits(duration));
            write_words(output, &[chunks.boundary(index as i64).to_bits()])
        }
        3 => {
            let Some([duration, index]) = read_words::<2>(input) else {
                return false;
            };
            let chunks = Chunks::new(f64::from_bits(duration));
            let range = chunks.audio_range(index as i64);
            write_words(output, &[range.start.to_bits(), range.end.to_bits()])
        }
        4 => {
            let Some([count, start, has_lower, lower, has_upper, upper, rate]) = read_words::<7>(input) else {
                return false;
            };
            let Ok(count) = usize::try_from(count) else {
                return false;
            };
            let start = f64::from_bits(start);
            let sample_rate = f64::from_bits(rate);
            let lower_cut = (has_lower != 0).then(|| f64::from_bits(lower));
            let upper_cut = (has_upper != 0).then(|| f64::from_bits(upper));
            let (range, out_start) = recognized_range(count, start, lower_cut, upper_cut, sample_rate);
            write_words(output, &[range.start as u64, range.end as u64, out_start.to_bits()])
        }
        5 => {
            let Some([boundary, count, start, rate]) = read_words::<4>(input) else {
                return false;
            };
            let Ok(count) = usize::try_from(count) else {
                return false;
            };
            let Some(range) = cut_window(f64::from_bits(boundary), count, f64::from_bits(start), f64::from_bits(rate)) else {
                return false;
            };
            write_words(output, &[range.start as u64, range.end as u64])
        }
        _ => false,
    }
}

fn cut(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((header, samples)) = input.split_first_chunk::<32>() else {
        return false;
    };
    let Some([boundary, start, rate, offset]) = read_words::<4>(header) else {
        return false;
    };
    let Ok(offset) = usize::try_from(offset) else {
        return false;
    };
    let result = cut_ne_bytes(
        f64::from_bits(boundary),
        samples,
        offset,
        f64::from_bits(start),
        f64::from_bits(rate),
    );
    write_words(output, &[result.to_bits()])
}

fn kept_words(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (chunks, []) = input.as_chunks::<8>() else {
        return false;
    };
    if chunks.len() < 4 || !(chunks.len() - 4).is_multiple_of(2) {
        return false;
    }
    let has_lower = u64::from_ne_bytes(chunks[0]) != 0;
    let lower = has_lower.then(|| f64::from_bits(u64::from_ne_bytes(chunks[1])));
    let has_upper = u64::from_ne_bytes(chunks[2]) != 0;
    let upper = has_upper.then(|| f64::from_bits(u64::from_ne_bytes(chunks[3])));
    let count = (chunks.len() - 4) / 2;
    if output.len() != count {
        return false;
    }
    let words: Vec<CaptionWord<'_>> = (0..count)
        .map(|i| CaptionWord {
            text: "",
            start: f64::from_bits(u64::from_ne_bytes(chunks[4 + i * 2])),
            end: f64::from_bits(u64::from_ne_bytes(chunks[5 + i * 2])),
        })
        .collect();
    output.fill(0);
    let mut iter = kept(&words, lower, upper).peekable();
    for (index, word) in words.iter().enumerate() {
        if iter.peek().is_some_and(|item| std::ptr::eq(*item, word)) {
            output[index] = 1;
            iter.next();
        }
    }
    true
}

fn phrases(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() < 24 {
            return None;
        }
        let space_width = f64::from_le_bytes(input[0..8].try_into().ok()?);
        let max_width = f64::from_le_bytes(input[8..16].try_into().ok()?);
        let count = usize::try_from(u64::from_le_bytes(input[16..24].try_into().ok()?)).ok()?;
        let mut rest = &input[24..];
        let mut words = Vec::with_capacity(count.min(1024));
        let mut widths = Vec::with_capacity(count.min(1024));
        for _ in 0..count {
            let (head, after) = rest.split_first_chunk::<28>()?;
            let start = f64::from_le_bytes(head[0..8].try_into().ok()?);
            let end = f64::from_le_bytes(head[8..16].try_into().ok()?);
            let width = f64::from_le_bytes(head[16..24].try_into().ok()?);
            let len = u32::from_le_bytes(head[24..28].try_into().ok()?) as usize;
            let (text_bytes, next) = after.split_at_checked(len)?;
            let text = std::str::from_utf8(text_bytes).ok()?;
            words.push(CaptionWord { text, start, end });
            widths.push(width);
            rest = next;
        }
        if !rest.is_empty() {
            return None;
        }
        let result = line_phrases(&words, &widths, space_width, max_width);
        let mut out = Vec::with_capacity(result.len() * 32);
        for phrase in result {
            out.extend_from_slice(&(phrase.words.start as u64).to_le_bytes());
            out.extend_from_slice(&(phrase.words.end as u64).to_le_bytes());
            out.extend_from_slice(&phrase.start.to_le_bytes());
            out.extend_from_slice(&phrase.end.to_le_bytes());
        }
        Some(out)
    })
}

loom_bridge::border! {
    answer telegram_video_captions_pcm_open = pcm_open;
    answer telegram_video_captions_phrases = phrases;
}

loom_bridge::border! {
    fill telegram_video_captions_window = window;
    fill telegram_video_captions_pcm_mix = pcm_mix;
    fill telegram_video_captions_chunks = chunks_query;
    fill telegram_video_captions_cut = cut;
    fill telegram_video_captions_kept = kept_words;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        text.ends_with("state: 0 }").then_some(id)
    }

    fn pack(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    #[test]
    fn roundtrips_window_pcm_cut_and_phrases() {
        let mut out = [0u8; 40];
        assert!(window(0, &pack(&[0.0f64.to_bits(), 4.0f64.to_bits(), 0, 0]), &mut out));
        let w = read_words::<5>(&out).unwrap();
        assert_eq!(w[3], 0);
        assert_eq!(w[4], 64000);

        let handle = id(pcm_open(0, &pack(&[0, 0, 0, 0]))).unwrap();
        let mut block = pack(&[1, 2, 8000, 0.0f64.to_bits(), 0.0f64.to_bits(), 4]);
        block.extend_from_slice(&[0, 64, 0, 192]);
        let mut samples = [0u8; 24];
        assert!(pcm_mix(handle, &block, &mut samples));
        let chunks = samples.as_chunks::<4>().0;
        assert_eq!(u32::from_ne_bytes(chunks[0]), 0);
        assert_eq!(u32::from_ne_bytes(chunks[1]), 4);
        let floats: Vec<f32> = chunks[2..6].iter().map(|&c| f32::from_ne_bytes(c)).collect();
        assert_eq!(floats, vec![0.5, 0.5, -0.5, -0.5]);

        let cut_in = pack(&[30.0f64.to_bits(), 24.5f64.to_bits(), 16000.0f64.to_bits(), 0]);
        let mut cut_out = [0u8; 8];
        assert!(cut(0, &cut_in, &mut cut_out));
        assert_eq!(f64::from_bits(u64::from_ne_bytes(cut_out)), 30.0);

        let mut phrase_in = Vec::new();
        phrase_in.extend_from_slice(&10.0f64.to_le_bytes());
        phrase_in.extend_from_slice(&100.0f64.to_le_bytes());
        phrase_in.extend_from_slice(&1u64.to_le_bytes());
        phrase_in.extend_from_slice(&0.0f64.to_le_bytes());
        phrase_in.extend_from_slice(&0.5f64.to_le_bytes());
        phrase_in.extend_from_slice(&30.0f64.to_le_bytes());
        phrase_in.extend_from_slice(&5u32.to_le_bytes());
        phrase_in.extend_from_slice(b"hello");
        assert!(format!("{:?}", phrases(0, &phrase_in)).ends_with("state: 0 }"));
    }
}
