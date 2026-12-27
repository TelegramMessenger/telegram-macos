use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_sound::{Captions, Levels, Pages, Rate, packets, stored_samples, waveform};

type KeptPages = Mutex<Pages>;
type KeptRate = Mutex<(Rate, Vec<i16>)>;
type KeptLevels = Mutex<(Levels, Vec<i16>)>;
type KeptCaptions = Mutex<Captions>;

fn pages_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || match id {
        0 => Some(Pages::new(u32::from_le_bytes(input.try_into().ok()?))),
        _ => input
            .is_empty()
            .then(|| {
                find::<KeptPages>(id)?
                    .lock()
                    .ok()
                    .map(|pages| pages.clone())
            })
            .flatten(),
    };
    keep(|_| 0, || make().map(Mutex::new))
}

fn pages_add(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((head, packet)) = input.split_first_chunk::<9>() else {
        return false;
    };
    let Ok(place) = <&mut [u8; 24]>::try_from(output) else {
        return false;
    };
    let Some(kept) = find::<KeptPages>(id) else {
        return false;
    };
    let Ok(mut pages) = kept.lock() else {
        return false;
    };
    let position = i64::from_le_bytes(head[..8].try_into().unwrap());
    pages.add(packet, position, head[8] != 0);
    place[0..8].copy_from_slice(&pages.position().to_le_bytes());
    place[8..16].copy_from_slice(&i64::from(pages.is_empty()).to_le_bytes());
    place[16..24].copy_from_slice(&i64::from(pages.is_full()).to_le_bytes());
    true
}

fn pages_next(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if !input.is_empty() {
            return None;
        }
        let kept = find::<KeptPages>(id)?;
        let mut pages = kept.lock().ok()?;
        let mut out = Vec::new();
        if pages.is_empty() {
            return Some(out);
        }
        pages.next(&mut out);
        out.extend_from_slice(&pages.position().to_le_bytes());
        let flags = u8::from(pages.is_empty()) | (u8::from(pages.is_full()) << 1);
        out.push(flags);
        Some(out)
    })
}

fn read_packets(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (list, end) = packets(input)?;
        let total = 16usize
            .checked_add(list.len().checked_mul(8)?)?
            .checked_add(
                list.iter()
                    .try_fold(0usize, |sum, packet| sum.checked_add(packet.len()))?,
            )?;
        let mut out = Vec::with_capacity(total);
        out.extend_from_slice(&end.to_le_bytes());
        out.extend_from_slice(&(list.len() as u64).to_le_bytes());
        for packet in &list {
            out.extend_from_slice(&(packet.len() as u64).to_le_bytes());
            out.extend_from_slice(packet);
        }
        Some(out)
    })
}

fn stored(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    *place = stored_samples(input).to_le_bytes();
    true
}

fn rate_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || match id {
        0 => Rate::new(i64::from_le_bytes(input.try_into().ok()?)),
        _ => input
            .is_empty()
            .then(|| {
                find::<KeptRate>(id)?
                    .lock()
                    .ok()
                    .map(|state| state.0.clone())
            })
            .flatten(),
    };
    keep(
        |_| 0,
        || make().map(|rate| Mutex::new((rate, Vec::<i16>::new()))),
    )
}

fn rate_room(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let Some(kept) = find::<KeptRate>(id) else {
        return false;
    };
    let Ok(state) = kept.lock() else {
        return false;
    };
    *place = (state.0.room(input) as u64).to_le_bytes();
    true
}

fn rate_convert(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() < 8 {
        return false;
    }
    let Some(kept) = find::<KeptRate>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let (rate, scratch) = &mut *state;
    let needed = rate.room(input);
    let body_len = output.len() - 8;
    if body_len / 2 < needed {
        return false;
    }
    if scratch.len() < needed {
        scratch.resize(needed, 0);
    }
    let Some(written) = rate.convert(input, &mut scratch[..needed]) else {
        return false;
    };
    let (body, tail) = output.split_at_mut(body_len);
    for (dst, &sample) in body
        .as_chunks_mut::<2>()
        .0
        .iter_mut()
        .zip(&scratch[..written])
    {
        *dst = sample.to_le_bytes();
    }
    tail.copy_from_slice(&(written as u64).to_le_bytes());
    true
}

fn rate_finish(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let Some(kept) = find::<KeptRate>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let (samples, count) = state.0.finish();
    place[0..2].copy_from_slice(&samples[0].to_le_bytes());
    place[2..4].copy_from_slice(&samples[1].to_le_bytes());
    place[4..6].copy_from_slice(&samples[2].to_le_bytes());
    place[6..8].copy_from_slice(&(count as u16).to_le_bytes());
    true
}

fn levels_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || match id {
        0 => input.is_empty().then(Levels::default),
        _ => input
            .is_empty()
            .then(|| {
                find::<KeptLevels>(id)?
                    .lock()
                    .ok()
                    .map(|state| state.0.clone())
            })
            .flatten(),
    };
    keep(
        |_| 0,
        || make().map(|levels| Mutex::new((levels, Vec::<i16>::new()))),
    )
}

fn levels_add(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() < 16 {
        return false;
    }
    let Some(kept) = find::<KeptLevels>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let (levels, scratch) = &mut *state;
    let pairs = input.as_chunks::<2>().0;
    let body_len = output.len() - 16;
    let (body, tail) = output.split_at_mut(body_len);
    let slots = body.as_chunks_mut::<4>().0;
    if slots.len() < pairs.len().div_ceil(1200) {
        return false;
    }
    scratch.clear();
    scratch.extend(pairs.iter().map(|&bytes| i16::from_le_bytes(bytes)));
    let mut reported = 0usize;
    levels.add(scratch, |level| {
        slots[reported] = level.to_le_bytes();
        reported += 1;
    });
    tail[..8].copy_from_slice(&(levels.peak_count() as u64).to_le_bytes());
    tail[8..16].copy_from_slice(&(reported as u64).to_le_bytes());
    true
}

fn levels_trim(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(range) = <&[u8; 16]>::try_from(input) else {
        return false;
    };
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let Some(kept) = find::<KeptLevels>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let start = f64::from_le_bytes(range[..8].try_into().unwrap());
    let end = f64::from_le_bytes(range[8..16].try_into().unwrap());
    state.0.trim(start, end);
    *place = (state.0.peak_count() as u64).to_le_bytes();
    true
}

fn levels_peaks(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if !input.is_empty() {
            return None;
        }
        let kept = find::<KeptLevels>(id)?;
        let state = kept.lock().ok()?;
        let peaks = state.0.peaks();
        let mut out = Vec::with_capacity(peaks.len().checked_mul(2)?);
        for &sample in peaks {
            out.extend_from_slice(&sample.to_le_bytes());
        }
        Some(out)
    })
}

fn pack_waveform(peaks: &[i16], buckets: usize) -> Option<Vec<u8>> {
    let built = waveform(peaks, buckets)?;
    let mut out = Vec::with_capacity(4usize.checked_add(built.samples.len().checked_mul(2)?)?);
    out.extend_from_slice(&built.peak.to_le_bytes());
    for &sample in &built.samples {
        out.extend_from_slice(&sample.to_le_bytes());
    }
    Some(out)
}

fn levels_waveform(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let buckets = usize::try_from(u64::from_le_bytes(input.try_into().ok()?)).ok()?;
        let kept = find::<KeptLevels>(id)?;
        let state = kept.lock().ok()?;
        pack_waveform(state.0.peaks(), buckets)
    })
}

fn make_waveform(buckets: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let buckets = usize::try_from(buckets).ok()?;
        let (pairs, []) = input.as_chunks::<2>() else {
            return None;
        };
        let peaks: Vec<i16> = pairs
            .iter()
            .map(|&bytes| i16::from_le_bytes(bytes))
            .collect();
        pack_waveform(&peaks, buckets)
    })
}

fn captions_open(rate: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || Captions::new(i64::try_from(rate).ok().filter(|_| input.is_empty())?);
    keep(|_| 0, || make().map(Mutex::new))
}

fn captions_convert(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let ([samples @ .., total], []) = output.as_chunks_mut::<4>() else {
        return false;
    };
    let Some(kept) = find::<KeptCaptions>(id) else {
        return false;
    };
    let Ok(mut captions) = kept.lock() else {
        return false;
    };
    let Some(made) = captions
        .convert(input, samples)
        .and_then(|made| u32::try_from(made).ok())
    else {
        return false;
    };
    *total = made.to_le_bytes();
    true
}

loom_bridge::border! {
    answer telegram_sound_pages_open = pages_open;
    answer telegram_sound_pages_next = pages_next;
    answer telegram_sound_packets = read_packets;
    answer telegram_sound_rate_open = rate_open;
    answer telegram_sound_levels_open = levels_open;
    answer telegram_sound_levels_peaks = levels_peaks;
    answer telegram_sound_levels_waveform = levels_waveform;
    answer telegram_sound_waveform = make_waveform;
    answer telegram_sound_captions_open = captions_open;
}

loom_bridge::border! {
    fill telegram_sound_pages_add = pages_add;
    fill telegram_sound_stored_samples = stored;
    fill telegram_sound_rate_room = rate_room;
    fill telegram_sound_rate_convert = rate_convert;
    fill telegram_sound_rate_finish = rate_finish;
    fill telegram_sound_levels_add = levels_add;
    fill telegram_sound_levels_trim = levels_trim;
    fill telegram_sound_captions_convert = captions_convert;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    #[test]
    fn pages_round_trip_and_reject_bad_lengths() {
        assert!(id(pages_open(0, &[1, 2, 3])).is_none());
        let writer = id(pages_open(0, &9u32.to_le_bytes())).unwrap();
        let mut state = [0u8; 24];
        assert!(!pages_add(writer, &[0; 8], &mut state));
        assert!(!pages_add(writer, &[0; 9], &mut [0; 23]));
        assert!(!pages_add(u64::MAX, &[0; 9], &mut state));
        let mut packet = 123i64.to_le_bytes().to_vec();
        packet.push(1);
        packet.extend_from_slice(&[5, 6, 7]);
        assert!(pages_add(writer, &packet, &mut state));
        let cloned = id(pages_open(writer, &[])).unwrap();
        assert!(id(pages_open(writer, &[0])).is_none());
        let next = id(pages_next(writer, &[])).unwrap();
        let page = find::<Vec<u8>>(next).unwrap();
        let raw = &page[..page.len() - 9];
        let unpacked = find::<Vec<u8>>(id(read_packets(0, raw)).unwrap()).unwrap();
        assert_eq!(i64::from_le_bytes(unpacked[0..8].try_into().unwrap()), 123);
        assert_eq!(u64::from_le_bytes(unpacked[8..16].try_into().unwrap()), 1);
        assert_eq!(&unpacked[24..], &[5, 6, 7]);
        let next_cloned = id(pages_next(cloned, &[])).unwrap();
        assert_eq!(*find::<Vec<u8>>(next_cloned).unwrap(), *page);
        let mut count = [0u8; 8];
        assert!(!stored(0, raw, &mut [0; 7]));
        assert!(stored(0, raw, &mut count));
    }

    #[test]
    fn rate_checks_buffers_and_clones() {
        assert!(id(rate_open(0, &0i64.to_le_bytes())).is_none());
        assert!(id(rate_open(0, &[0; 7])).is_none());
        let rate = id(rate_open(0, &16_000i64.to_le_bytes())).unwrap();
        let input: Vec<u8> = [1000i16, -2000]
            .iter()
            .flat_map(|s| s.to_le_bytes())
            .collect();
        let mut room = [0u8; 8];
        assert!(rate_room(rate, &input, &mut room));
        assert_eq!(u64::from_le_bytes(room), 3);
        assert!(!rate_convert(rate, &input, &mut [0; 7]));
        assert!(!rate_convert(rate, &input, &mut [0; 12]));
        let mut out = [0u8; 14];
        assert!(rate_convert(rate, &input, &mut out));
        assert_eq!(u64::from_le_bytes(out[6..14].try_into().unwrap()), 3);
        let cloned = id(rate_open(rate, &[])).unwrap();
        let mut tail = [0u8; 8];
        assert!(!rate_finish(cloned, &[1], &mut tail));
        assert!(!rate_finish(cloned, &[], &mut [0; 7]));
        assert!(rate_finish(cloned, &[], &mut tail));
        assert_eq!(u16::from_le_bytes(tail[6..8].try_into().unwrap()), 3);
    }

    #[test]
    fn levels_and_waveform_reject_bad_inputs() {
        assert!(id(levels_open(0, &[1])).is_none());
        let meter = id(levels_open(0, &[])).unwrap();
        let input: Vec<u8> = [4000i16; 1200]
            .iter()
            .flat_map(|s| s.to_le_bytes())
            .collect();
        assert!(!levels_add(meter, &input, &mut [0; 15]));
        assert!(!levels_add(meter, &input, &mut [0; 16]));
        let mut out = [0u8; 20];
        assert!(levels_add(meter, &input, &mut out));
        assert_eq!(f32::from_le_bytes(out[0..4].try_into().unwrap()), 1.0);
        assert_eq!(u64::from_le_bytes(out[4..12].try_into().unwrap()), 0);
        assert_eq!(u64::from_le_bytes(out[12..20].try_into().unwrap()), 1);
        assert!(id(levels_waveform(meter, &10u64.to_le_bytes())).is_some());
        assert!(id(levels_waveform(meter, &0u64.to_le_bytes())).is_none());
        assert!(id(make_waveform(10, &[1, 2, 3])).is_none());
        let mut peak_count = [0u8; 8];
        assert!(!levels_trim(meter, &[0; 15], &mut peak_count));
        assert!(levels_trim(
            meter,
            &[0.0f64.to_le_bytes(), 0.5f64.to_le_bytes()].concat(),
            &mut peak_count
        ));
    }

    #[test]
    fn captions_check_rates_objects_and_sizes() {
        for rate in [0, 7_999, 192_001, u64::MAX] {
            assert!(id(captions_open(rate, &[])).is_none(), "{rate}");
        }
        assert!(id(captions_open(48_000, &[0])).is_none());
        let input: Vec<u8> = (0..2_880i16)
            .flat_map(|at| (at * 11).to_le_bytes())
            .collect();
        let captions = id(captions_open(48_000, &[])).unwrap();
        let fresh = id(captions_open(48_000, &[])).unwrap();
        let levels = id(levels_open(0, &[])).unwrap();
        let mut output = vec![7u8; 962 * 4];
        for (wrong, sound) in [(u64::MAX, &input), (levels, &input)] {
            assert!(!captions_convert(wrong, sound, &mut output));
        }
        for size in [0, 3, 4, 944 * 4, 945 * 4 - 1, 945 * 4 + 1] {
            assert!(
                !captions_convert(captions, &input, &mut output[..size]),
                "{size}"
            );
        }
        assert!(output.iter().all(|&byte| byte == 7));
        let mut least = vec![0u8; 945 * 4];
        assert!(captions_convert(captions, &input, &mut output));
        assert!(captions_convert(fresh, &input, &mut least));
        assert_eq!(output[..944 * 4], least[..944 * 4]);
        assert_eq!(output[961 * 4..], 944u32.to_le_bytes());
        assert_eq!(least[944 * 4..], 944u32.to_le_bytes());
        for sound in [&[][..], &[1]] {
            assert!(captions_convert(captions, sound, &mut output[..4]));
            assert_eq!(output[..4], [0; 4]);
        }
    }

    #[test]
    fn captions_fit_into_the_room_that_swift_gives() {
        for rate in (8_000..=192_000)
            .step_by(61)
            .chain([16_000, 44_100, 48_000, 192_000])
        {
            let captions = id(captions_open(rate, &[])).unwrap();
            for count in [1, 2, 3, 40, 441, 7, 1_025, 1, 90] {
                let last = count * 16_000 / rate as usize + 1;
                let mut output = vec![0u8; (last + 1) * 4];
                assert!(
                    captions_convert(captions, &vec![1; count * 2], &mut output),
                    "{rate} {count}"
                );
            }
        }
    }
}
