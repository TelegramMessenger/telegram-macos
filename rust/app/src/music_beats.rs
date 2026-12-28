use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_music_beats::{Beats, Features, Frame};

fn read_f64(bytes: &[u8], at: usize) -> f64 {
    f64::from_ne_bytes(bytes[at..at + 8].try_into().unwrap())
}

fn write_f64(bytes: &mut [u8], at: usize, value: f64) {
    bytes[at..at + 8].copy_from_slice(&value.to_ne_bytes());
}

fn pack_frames(frames: &[Frame]) -> Vec<u8> {
    let mut out = Vec::with_capacity(frames.len() * 20);
    for frame in frames {
        out.extend_from_slice(&frame.time.to_le_bytes());
        out.extend_from_slice(&frame.bass.to_le_bytes());
        out.extend_from_slice(&frame.level.to_le_bytes());
        out.extend_from_slice(&frame.flux.to_le_bytes());
    }
    out
}

fn features_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        if input.len() != 8 {
            return None;
        }
        Some(Mutex::new(Features::new(read_f64(input, 0))?))
    })
}

fn features_reset(handle: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() != 8 || !output.is_empty() {
        return false;
    }
    let Some(state) = find::<Mutex<Features>>(handle) else {
        return false;
    };
    let Ok(mut features) = state.lock() else {
        return false;
    };
    features.reset(read_f64(input, 0));
    true
}

fn features_status(handle: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() || output.len() != 16 {
        return false;
    }
    let Some(state) = find::<Mutex<Features>>(handle) else {
        return false;
    };
    let Ok(features) = state.lock() else {
        return false;
    };
    write_f64(output, 0, features.buffered() as f64);
    write_f64(output, 8, features.next_time());
    true
}

fn features_append_f32(handle: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() % 4 != 0 {
            return None;
        }
        let state = find::<Mutex<Features>>(handle)?;
        let mut features = state.lock().ok()?;
        let samples: Vec<f32> =
            input.chunks_exact(4).map(|chunk| f32::from_ne_bytes(chunk.try_into().unwrap())).collect();
        Some(pack_frames(&features.append(&samples)))
    })
}

fn features_append_i16(handle: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() < 4 || (input.len() - 4) % 2 != 0 {
            return None;
        }
        let channels = u32::from_ne_bytes(input[..4].try_into().unwrap()) as usize;
        let state = find::<Mutex<Features>>(handle)?;
        let mut features = state.lock().ok()?;
        let samples: Vec<i16> =
            input[4..].chunks_exact(2).map(|chunk| i16::from_ne_bytes(chunk.try_into().unwrap())).collect();
        Some(pack_frames(&features.append_whole(&samples, channels)))
    })
}

fn beats_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        if input.len() != 8 {
            return None;
        }
        let rate = read_f64(input, 0);
        if !rate.is_finite() || rate <= 0.0 {
            return None;
        }
        Some(Mutex::new(Beats::new(rate)))
    })
}

fn beats_reset(handle: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() || !output.is_empty() {
        return false;
    }
    let Some(state) = find::<Mutex<Beats>>(handle) else {
        return false;
    };
    let Ok(mut beats) = state.lock() else {
        return false;
    };
    beats.reset();
    true
}

fn beats_tempo(handle: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() || output.len() != 8 {
        return false;
    }
    let Some(state) = find::<Mutex<Beats>>(handle) else {
        return false;
    };
    let Ok(beats) = state.lock() else {
        return false;
    };
    let Some(tempo) = beats.tempo() else {
        return false;
    };
    write_f64(output, 0, tempo);
    true
}

fn beats_append(handle: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() % 32 != 0 || !output.is_empty() {
        return false;
    }
    let Some(state) = find::<Mutex<Beats>>(handle) else {
        return false;
    };
    let Ok(mut beats) = state.lock() else {
        return false;
    };
    let frames: Vec<Frame> = input
        .chunks_exact(32)
        .map(|chunk| Frame {
            time: read_f64(chunk, 0),
            bass: read_f64(chunk, 8) as f32,
            level: read_f64(chunk, 16) as f32,
            flux: read_f64(chunk, 24) as f32,
        })
        .collect();
    beats.append(&frames);
    true
}

fn beats_sample(handle: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() != 8 || output.len() != 112 {
        return false;
    }
    let Some(state) = find::<Mutex<Beats>>(handle) else {
        return false;
    };
    let Ok(beats) = state.lock() else {
        return false;
    };
    let Some(pulse) = beats.sample(read_f64(input, 0)) else {
        return false;
    };
    write_f64(output, 0, pulse.beat);
    write_f64(output, 8, pulse.surge);
    write_f64(output, 16, pulse.bass);
    write_f64(output, 24, pulse.energy);
    write_f64(output, 32, pulse.since);
    write_f64(output, 40, pulse.accent);
    write_f64(output, 48, pulse.step);
    let mut count = 0usize;
    for hit in pulse.recent.into_iter().flatten() {
        write_f64(output, 64 + count * 16, hit.since);
        write_f64(output, 72 + count * 16, hit.accent);
        count += 1;
    }
    write_f64(output, 56, count as f64);
    true
}

loom_bridge::border! {
    answer telegram_music_features_open = features_open;
    answer telegram_music_features_append_f32 = features_append_f32;
    answer telegram_music_features_append_i16 = features_append_i16;
    answer telegram_music_beats_open = beats_open;
}

loom_bridge::border! {
    fill telegram_music_features_reset = features_reset;
    fill telegram_music_features_status = features_status;
    fill telegram_music_beats_reset = beats_reset;
    fill telegram_music_beats_tempo = beats_tempo;
    fill telegram_music_beats_append = beats_append;
    fill telegram_music_beats_sample = beats_sample;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let start = text.find("id: ")? + 4;
        let end = text[start..].find(',')? + start;
        text[start..end].parse().ok().filter(|&n| n != 0)
    }

    #[test]
    fn extracts_features_and_beats_through_border() {
        let rate = 44100.0f64;
        let handle = id(features_open(0, &rate.to_ne_bytes())).unwrap();
        let raw = vec![0u8; 2048 * 4];
        let ans = features_append_f32(handle, &raw);
        let text = format!("{ans:?}");
        assert!(text.contains("length: 20, state: 0"));
        let mut status = [0u8; 16];
        assert!(features_status(handle, &[], &mut status));
        assert_eq!(read_f64(&status, 0), 2048.0);

        let fps = rate / 512.0;
        let beats = id(beats_open(0, &fps.to_ne_bytes())).unwrap();
        let mut tempo = [0u8; 8];
        assert!(!beats_tempo(beats, &[], &mut tempo));
        assert!(beats_reset(beats, &[], &mut []));
    }
}
