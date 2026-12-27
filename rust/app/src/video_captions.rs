use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::{ops::Range, sync::Mutex};
use video_captions::{AudioWindow, CaptionWord, Pcm, PcmBlock, SAMPLE_RATE, cut, line_phrases};

const LONGEST_WINDOW: usize = 91 * SAMPLE_RATE as usize + 1;

struct Mixer {
    pcm: Pcm,
    first: usize,
    samples: Vec<f32>,
}

type KeptMixer = Mutex<Mixer>;

fn number(bytes: &[u8]) -> Option<f64> {
    Some(f64::from_le_bytes(bytes.try_into().ok()?))
}

fn whole(bytes: &[u8]) -> Option<usize> {
    usize::try_from(u64::from_le_bytes(bytes.try_into().ok()?)).ok()
}

fn open(input: &[u8]) -> Option<Mixer> {
    let window = match input.as_chunks::<8>() {
        ([], []) => None,
        ([lower, upper, origin], []) => Some(AudioWindow::new(
            f64::from_le_bytes(*lower)..f64::from_le_bytes(*upper),
            Some(f64::from_le_bytes(*origin)),
        )?),
        _ => return None,
    };
    Some(Mixer {
        pcm: Pcm::new(window.as_ref()),
        first: window.map_or(0, |window| window.sample_range().start),
        samples: Vec::new(),
    })
}

fn mixer_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || match id {
        0 => open(input),
        _ => {
            let kept = find::<KeptMixer>(id)?;
            let kept = kept.lock().ok()?;
            input.is_empty().then(|| Mixer {
                pcm: kept.pcm.clone(),
                first: kept.first,
                samples: Vec::new(),
            })
        }
    };
    keep(|_| 0, || make().map(Mutex::new))
}

fn reach(first: usize, length: usize, offset: f64, spanned: f64) -> Range<usize> {
    let place = |sample: f64| ((sample - first as f64).max(0.0) as usize).min(length);
    place(offset.floor() - 4.0)..place((offset + spanned).ceil() + 4.0)
}

fn mix(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((head, data)) = input.split_first_chunk::<48>() else {
        return false;
    };
    let (
        Some(channels),
        Some(sample_count),
        Some(sample_rate),
        Some(pts),
        Some(start),
        Some(length),
    ) = (
        whole(&head[0..8]),
        whole(&head[8..16]),
        whole(&head[16..24]).and_then(|rate| u32::try_from(rate).ok()),
        number(&head[24..32]),
        number(&head[32..40]),
        whole(&head[40..48]),
    )
    else {
        return false;
    };
    let ([at, taken, values @ ..], []) = output.as_chunks_mut::<4>() else {
        return false;
    };
    if length > LONGEST_WINDOW || sample_rate == 0 {
        return false;
    }
    let Some(kept) = find::<KeptMixer>(id) else {
        return false;
    };
    let Ok(mut kept) = kept.lock() else {
        return false;
    };
    let Mixer {
        pcm,
        first,
        samples,
    } = &mut *kept;
    samples.resize(length, 0.0);
    let rate = f64::from(SAMPLE_RATE);
    let reached = reach(
        *first,
        length,
        (pts - start) * rate,
        sample_count as f64 * rate / f64::from(sample_rate),
    );
    if reached.len() > values.len() {
        return false;
    }
    let block = PcmBlock {
        data,
        channels,
        sample_count,
        sample_rate,
        pts,
    };
    if !pcm.mix(block, start, samples) {
        return false;
    }
    *at = (reached.start as u32).to_le_bytes();
    *taken = (reached.len() as u32).to_le_bytes();
    for (value, sample) in values.iter_mut().zip(&samples[reached]) {
        *value = sample.to_le_bytes();
    }
    true
}

fn quiet_cut(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (Some((head, heard)), Ok(place)) = (
        input.split_first_chunk::<40>(),
        <&mut [u8; 8]>::try_from(output),
    ) else {
        return false;
    };
    let (Some(boundary), Some(start), Some(sample_rate), Some(length), Some(at), (heard, [])) = (
        number(&head[0..8]),
        number(&head[8..16]),
        number(&head[16..24]),
        whole(&head[24..32]),
        whole(&head[32..40]),
        heard.as_chunks::<4>(),
    ) else {
        return false;
    };
    if length > LONGEST_WINDOW {
        return false;
    }
    let mut samples = vec![0.0; length];
    let Some(reached) = samples
        .get_mut(at..)
        .and_then(|rest| rest.get_mut(..heard.len()))
    else {
        return false;
    };
    for (sample, value) in reached.iter_mut().zip(heard) {
        *sample = f32::from_le_bytes(*value);
    }
    *place = cut(boundary, &samples, start, sample_rate).to_le_bytes();
    true
}

fn phrases(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (head, mut rest) = input.split_first_chunk::<16>()?;
        let mut words = Vec::new();
        let mut widths = Vec::new();
        while let Some((fields, tail)) = rest.split_first_chunk::<32>() {
            let (text, tail) = tail.split_at_checked(whole(&fields[24..32])?)?;
            words.push(CaptionWord {
                text: std::str::from_utf8(text).ok()?,
                start: number(&fields[0..8])?,
                end: number(&fields[8..16])?,
            });
            widths.push(number(&fields[16..24])?);
            rest = tail;
        }
        if !rest.is_empty() {
            return None;
        }
        let lines = line_phrases(&words, &widths, number(&head[0..8])?, number(&head[8..16])?);
        let mut out = Vec::with_capacity(lines.len().checked_mul(32)?);
        for line in lines {
            out.extend_from_slice(&(line.words.start as u64).to_le_bytes());
            out.extend_from_slice(&(line.words.end as u64).to_le_bytes());
            out.extend_from_slice(&line.start.to_le_bytes());
            out.extend_from_slice(&line.end.to_le_bytes());
        }
        Some(out)
    })
}

loom_bridge::border! {
    answer telegram_video_captions_mixer_open = mixer_open;
    answer telegram_video_captions_phrases = phrases;
}

loom_bridge::border! {
    fill telegram_video_captions_mix = mix;
    fill telegram_video_captions_cut = quiet_cut;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn kept_mixer() -> u64 {
        let text = format!("{:?}", mixer_open(0, &[]));
        text.split(['{', ':', ','])
            .nth(2)
            .unwrap()
            .trim()
            .parse()
            .unwrap()
    }

    fn block(
        rate: u32,
        channels: usize,
        count: usize,
        pts: f64,
        length: usize,
        data: &[u8],
    ) -> Vec<u8> {
        let mut input = Vec::new();
        for value in [
            channels as u64,
            count as u64,
            u64::from(rate),
            pts.to_bits(),
            0,
            length as u64,
        ] {
            input.extend_from_slice(&value.to_le_bytes());
        }
        input.extend_from_slice(data);
        input
    }

    #[test]
    fn mixing_through_the_border_gives_the_samples_of_the_crate() {
        for rate in [8000, 11025, 16000, 44100, 48000, 192_000] {
            let id = kept_mixer();
            let mut direct = Pcm::new(None);
            let (mut expected, mut samples) = (vec![0.0f32; 9000], vec![0.0f32; 9000]);
            let mut from = 0usize;
            for (turn, count) in [1, 700, 2, 1024, 3000, 5, 4096, 1024]
                .into_iter()
                .enumerate()
            {
                let data: Vec<u8> = (0..count * 4)
                    .map(|byte| (byte * 37 + turn) as u8)
                    .collect();
                let pts = (from + turn / 3 * 50) as f64 / f64::from(rate) - 0.001;
                from += count;
                let heard = direct.mix(
                    PcmBlock {
                        data: &data,
                        channels: 2,
                        sample_count: count,
                        sample_rate: rate,
                        pts,
                    },
                    0.0,
                    &mut expected,
                );
                let mut output = vec![0; (18 + count * 2) * 4];
                assert_eq!(
                    mix(id, &block(rate, 2, count, pts, 9000, &data), &mut output),
                    heard
                );
                if heard {
                    let (words, _) = output.as_chunks::<4>();
                    let at = u32::from_le_bytes(words[0]) as usize;
                    for (sample, value) in samples[at..]
                        .iter_mut()
                        .zip(&words[2..][..u32::from_le_bytes(words[1]) as usize])
                    {
                        *sample = f32::from_le_bytes(*value);
                    }
                }
                assert!(
                    expected
                        .iter()
                        .zip(&samples)
                        .all(|(a, b)| a.to_bits() == b.to_bits()),
                    "{rate} {turn}"
                );
            }
        }
    }

    #[test]
    fn wrong_sizes_are_refused() {
        let id = kept_mixer();
        let input = block(16000, 1, 2, 0.0, 10, &[0, 64, 0, 64]);
        assert!(!mix(id, &input[..47], &mut [0; 80]));
        assert!(!mix(id, &input, &mut [0; 7]));
        assert!(!mix(id, &input, &mut [0; 8]));
        assert!(!mix(id, &input, &mut [0; 81]));
        assert!(!mix(u64::MAX, &input, &mut [0; 80]));
        assert!(!mix(id, &block(0, 1, 2, 0.0, 10, &[0; 4]), &mut [0; 80]));
        assert!(!mix(
            id,
            &block(16000, 1, 2, 0.0, LONGEST_WINDOW + 1, &[0; 4]),
            &mut [0; 80]
        ));
        assert!(mix(id, &input, &mut [0; 80]));
        assert!(open(&[0; 7]).is_none());
        assert!(open(&[0; 24]).is_none());
        let mut head = [0; 40];
        head[24] = 4;
        assert!(quiet_cut(0, &head, &mut [0; 8]));
        assert!(!quiet_cut(0, &head[..39], &mut [0; 8]));
        assert!(!quiet_cut(0, &head, &mut [0; 7]));
        head[32] = 5;
        assert!(!quiet_cut(0, &head, &mut [0; 8]));
    }
}
