use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_media_mix::{Resampler, Size, Track, Transform, place_into};

type KeptResampler = Mutex<(Option<Resampler>, Vec<[f32; 2]>)>;

struct MixState {
    mixed: Vec<f32>,
    scratch: Vec<f32>,
    track: u64,
    target_offset: usize,
    target_len: usize,
    first: i64,
    start: usize,
    offset: f64,
    volume: f32,
}

type KeptMix = Mutex<MixState>;

struct PlaceRequest {
    src: Size,
    dst: Size,
    transform: Transform,
}

fn u32s<const N: usize>(input: &[u8]) -> Option<[u32; N]> {
    if input.len() != N * 4 {
        return None;
    }
    let chunks = input.as_chunks::<4>().0;
    Some(std::array::from_fn(|i| u32::from_le_bytes(chunks[i])))
}

fn u64s<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
    if input.len() != N * 8 {
        return None;
    }
    let chunks = input.as_chunks::<8>().0;
    Some(std::array::from_fn(|i| u64::from_le_bytes(chunks[i])))
}

fn resample_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if id != 0 {
                if !input.is_empty() {
                    return None;
                }
                let kept = find::<KeptResampler>(id)?;
                let guard = kept.lock().ok()?;
                return Some(Mutex::new((guard.0.clone(), Vec::<[f32; 2]>::new())));
            }
            let [input_rate, output_rate] = u32s::<2>(input)?;
            Some(Mutex::new((
                Some(Resampler::new(input_rate, output_rate)?),
                Vec::<[f32; 2]>::new(),
            )))
        },
    )
}

fn resample_write(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let (frames, []) = input.as_chunks::<8>() else {
        return false;
    };
    let Some(kept) = find::<KeptResampler>(id) else {
        return false;
    };
    let Ok(mut guard) = kept.lock() else {
        return false;
    };
    let (resampler, pending) = &mut *guard;
    let Some(resampler) = resampler.as_mut() else {
        return false;
    };
    pending.clear();
    let mut chunk = [[0.0f32; 2]; 256];
    for group in frames.chunks(256) {
        for (slot, raw) in chunk.iter_mut().zip(group) {
            *slot = [
                f32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]),
                f32::from_le_bytes([raw[4], raw[5], raw[6], raw[7]]),
            ];
        }
        resampler.write(&chunk[..group.len()], pending);
    }
    *place = (pending.len() as u64).to_le_bytes();
    true
}

fn resample_finish(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let Some(kept) = find::<KeptResampler>(id) else {
        return false;
    };
    let Ok(mut guard) = kept.lock() else {
        return false;
    };
    let (resampler, pending) = &mut *guard;
    pending.clear();
    if let Some(resampler) = resampler.take() {
        resampler.finish(pending);
    }
    *place = (pending.len() as u64).to_le_bytes();
    true
}

fn resample_read(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Some(kept) = find::<KeptResampler>(id) else {
        return false;
    };
    let Ok(mut guard) = kept.lock() else {
        return false;
    };
    let pending = &mut guard.1;
    let (slots, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if slots.len() != pending.len() {
        return false;
    }
    for (dst, &[left, right]) in slots.iter_mut().zip(pending.iter()) {
        dst[..4].copy_from_slice(&left.to_le_bytes());
        dst[4..].copy_from_slice(&right.to_le_bytes());
    }
    pending.clear();
    true
}

fn track_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(Track::half, || {
        if id != 0 {
            return None;
        }
        let [input_rate, output_rate, source, channels] = u32s::<4>(input)?;
        Track::new(input_rate, output_rate, source as usize, channels as usize)
    })
}

fn buffer_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if id != 0 || !input.is_empty() {
                return None;
            }
            Some(Mutex::new(MixState {
                mixed: Vec::new(),
                scratch: Vec::new(),
                track: 0,
                target_offset: 0,
                target_len: 0,
                first: 0,
                start: 0,
                offset: 0.0,
                volume: 0.0,
            }))
        },
    )
}

fn mix_reset(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 1 {
        return false;
    }
    let Some([count]) = u64s::<1>(input) else {
        return false;
    };
    let Ok(count) = usize::try_from(count) else {
        return false;
    };
    if count > 64 * 1024 * 1024 {
        return false;
    }
    let Some(kept) = find::<KeptMix>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    state.mixed.clear();
    state.mixed.resize(count, 0.0);
    state.track = 0;
    state.target_offset = 0;
    state.target_len = 0;
    output[0] = 1;
    true
}

fn mix_prepare(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 1 {
        return false;
    }
    let Some(
        [
            track,
            target_offset,
            target_len,
            first,
            start,
            offset_bits,
            volume_bits,
        ],
    ) = u64s::<7>(input)
    else {
        return false;
    };
    let (Ok(target_offset), Ok(target_len), Ok(start)) = (
        usize::try_from(target_offset),
        usize::try_from(target_len),
        usize::try_from(start),
    ) else {
        return false;
    };
    let Some(kept) = find::<KeptMix>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let Some(end) = target_offset.checked_add(target_len) else {
        return false;
    };
    if end > state.mixed.len() {
        return false;
    }
    state.track = track;
    state.target_offset = target_offset;
    state.target_len = target_len;
    state.first = first as i64;
    state.start = start;
    state.offset = f64::from_bits(offset_bits);
    state.volume = f32::from_bits(volume_bits as u32);
    output[0] = 1;
    true
}

fn mix_add(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 1 {
        return false;
    }
    let (samples, []) = input.as_chunks::<4>() else {
        return false;
    };
    let Some(kept) = find::<KeptMix>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let Some(track) = find::<Track>(state.track) else {
        return false;
    };
    let MixState {
        mixed,
        scratch,
        target_offset,
        target_len,
        first,
        start,
        offset,
        volume,
        ..
    } = &mut *state;
    let Some(target) = mixed.get_mut(*target_offset..(*target_offset + *target_len)) else {
        return false;
    };
    scratch.clear();
    scratch.reserve(samples.len());
    scratch.extend(samples.iter().map(|raw| f32::from_le_bytes(*raw)));
    if !track.add(scratch, *first, *start, *offset, *volume, target) {
        return false;
    }
    output[0] = 1;
    true
}

fn mix_take(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let (slots, []) = output.as_chunks_mut::<4>() else {
        return false;
    };
    let Some(kept) = find::<KeptMix>(id) else {
        return false;
    };
    let Ok(state) = kept.lock() else {
        return false;
    };
    if slots.len() != state.mixed.len() {
        return false;
    }
    for (dst, &sample) in slots.iter_mut().zip(&state.mixed) {
        *dst = sample.to_le_bytes();
    }
    true
}

fn place_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if id != 0 {
                return None;
            }
            let [sw, sh, dw, dh, m11, m12, m21, m22, tx, ty] = u64s::<10>(input)?;
            let src = Size {
                width: usize::try_from(sw).ok()?,
                height: usize::try_from(sh).ok()?,
            };
            let dst = Size {
                width: usize::try_from(dw).ok()?,
                height: usize::try_from(dh).ok()?,
            };
            let transform = Transform {
                matrix: [
                    f64::from_bits(m11),
                    f64::from_bits(m12),
                    f64::from_bits(m21),
                    f64::from_bits(m22),
                ],
                translation: [f64::from_bits(tx), f64::from_bits(ty)],
            };
            Some(PlaceRequest {
                src,
                dst,
                transform,
            })
        },
    )
}

fn place_run(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(req) = find::<PlaceRequest>(id) else {
        return false;
    };
    place_into(input, req.src, req.dst, req.transform, output)
}

loom_bridge::border! {
    answer telegram_media_mix_resample_open = resample_open;
    answer telegram_media_mix_track_open = track_open;
    answer telegram_media_mix_buffer_open = buffer_open;
    answer telegram_media_mix_place_open = place_open;
}

loom_bridge::border! {
    fill telegram_media_mix_resample_write = resample_write;
    fill telegram_media_mix_resample_finish = resample_finish;
    fill telegram_media_mix_resample_read = resample_read;
    fill telegram_media_mix_reset = mix_reset;
    fill telegram_media_mix_prepare = mix_prepare;
    fill telegram_media_mix_add = mix_add;
    fill telegram_media_mix_take = mix_take;
    fill telegram_media_mix_place_run = place_run;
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
    fn media_mix_border_validates_inputs_and_runs() {
        let bad_rate: [u8; 8] = [0; 8];
        assert!(id(resample_open(0, &bad_rate)).is_none());
        let rates: Vec<u8> = [44100u32, 48000]
            .into_iter()
            .flat_map(u32::to_le_bytes)
            .collect();
        let resampler = id(resample_open(0, &rates)).unwrap();
        let mut count_out = [0u8; 8];
        assert!(!resample_write(resampler, &[0u8; 7], &mut count_out));
        let input: Vec<u8> = (0..100)
            .flat_map(|_| [0.5f32.to_le_bytes(), (-0.5f32).to_le_bytes()].concat())
            .collect();
        assert!(resample_write(resampler, &input, &mut count_out));
        let count = u64::from_le_bytes(count_out) as usize;
        let mut pcm = vec![0u8; count * 8];
        assert!(resample_read(resampler, &[], &mut pcm));
        assert!(resample_finish(resampler, &[], &mut count_out));

        let track_args: Vec<u8> = [44100u32, 48000, 2, 2]
            .into_iter()
            .flat_map(u32::to_le_bytes)
            .collect();
        let track = id(track_open(0, &track_args)).unwrap();
        let buf = id(buffer_open(0, &[])).unwrap();
        let mut ok = [0u8; 1];
        assert!(mix_reset(buf, &16u64.to_le_bytes(), &mut ok));
        let prep: Vec<u8> = [
            track,
            0,
            16,
            0,
            0,
            0.0f64.to_bits(),
            u64::from(0.5f32.to_bits()),
        ]
        .into_iter()
        .flat_map(u64::to_le_bytes)
        .collect();
        assert!(mix_prepare(buf, &prep, &mut ok));
        assert!(mix_add(buf, &[0u8; 64], &mut ok));
        let mut mixed = [0u8; 64];
        assert!(mix_take(buf, &[], &mut mixed));

        let req_args: Vec<u8> = [
            4u64,
            4,
            2,
            2,
            0.5f64.to_bits(),
            0.0f64.to_bits(),
            0.0f64.to_bits(),
            0.5f64.to_bits(),
            0.0f64.to_bits(),
            0.0f64.to_bits(),
        ]
        .into_iter()
        .flat_map(u64::to_le_bytes)
        .collect();
        let req = id(place_open(0, &req_args)).unwrap();
        let src = vec![128u8; 4 * 4 + 2 * 2 * 2];
        let mut dst = vec![0u8; 2 * 2 + 1 * 1 * 2];
        assert!(place_run(req, &src, &mut dst));
        assert!(!place_run(req, &src[..4], &mut dst));
    }
}
