use telegram_speech_features::{
    AudioWaveform, MAX_BITSTREAM_BYTES, MAX_PEAKS_COUNT, MAX_WAVEFORM_SAMPLES, SubjectSticker,
    is_speaking, make_bitstream, peaks_from_samples, speech_only,
};

fn waveform_from_bitstream(bits_per_sample: u64, input: &[u8], output: &mut [u8]) -> bool {
    if bits_per_sample != 5 || input.len() > MAX_BITSTREAM_BYTES {
        return false;
    }
    let expected = (input.len() * 8 / 5) * 2;
    if output.len() != expected {
        return false;
    }
    let built = AudioWaveform::from_bitstream(input, 5);
    if built.samples.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&built.samples);
    true
}

fn waveform_make_bitstream(peak_bits: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(bits) = u32::try_from(peak_bits) else {
        return false;
    };
    let num_samples = input.len() / 2;
    if num_samples > MAX_WAVEFORM_SAMPLES {
        return false;
    }
    let expected = (num_samples * 5 + 7) / 8;
    if output.len() != expected {
        return false;
    }
    let built = make_bitstream(input, i32::from_ne_bytes(bits.to_ne_bytes()));
    if built.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&built);
    true
}

fn waveform_peaks(count: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(count) = usize::try_from(count) else {
        return false;
    };
    if count == 0 || count > MAX_PEAKS_COUNT || input.len() < 2 {
        return false;
    }
    let Some(expected) = count.checked_mul(8) else {
        return false;
    };
    if output.len() != expected {
        return false;
    }
    let peaks = peaks_from_samples(input, count);
    if peaks.len() != count {
        return false;
    }
    for (slot, value) in output.as_chunks_mut::<8>().0.iter_mut().zip(peaks) {
        *slot = value.to_le_bytes();
    }
    true
}

fn sticker_layout(outline: u64, input: &[u8], output: &mut [u8]) -> bool {
    if outline > 1 {
        return false;
    }
    let Ok(params) = <&[u8; 24]>::try_from(input) else {
        return false;
    };
    let Ok(place) = <&mut [u8; 24]>::try_from(output) else {
        return false;
    };
    let width = i64::from_le_bytes(params[0..8].try_into().unwrap());
    let height = i64::from_le_bytes(params[8..16].try_into().unwrap());
    let side = i64::from_le_bytes(params[16..24].try_into().unwrap());
    let sticker = SubjectSticker::new(width, height, side, outline != 0);
    place[0..8].copy_from_slice(&sticker.width.to_le_bytes());
    place[8..16].copy_from_slice(&sticker.height.to_le_bytes());
    place[16..24].copy_from_slice(&sticker.inset.to_le_bytes());
    true
}

fn sticker_outline(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((head, pixels)) = input.split_first_chunk::<24>() else {
        return false;
    };
    if pixels.len() != output.len() {
        return false;
    }
    let Some(width) = usize::try_from(u64::from_le_bytes(head[0..8].try_into().unwrap())).ok() else {
        return false;
    };
    let Some(height) = usize::try_from(u64::from_le_bytes(head[8..16].try_into().unwrap())).ok() else {
        return false;
    };
    let Some(bytes_per_row) = usize::try_from(u64::from_le_bytes(head[16..24].try_into().unwrap())).ok() else {
        return false;
    };
    if width == 0
        || height == 0
        || bytes_per_row < 4
        || width > bytes_per_row / 4
        || height > output.len() / bytes_per_row
    {
        return false;
    }
    output.copy_from_slice(pixels);
    SubjectSticker::outline(output, width, height, bytes_per_row);
    true
}

fn vad_only(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (chunks, []) = input.as_chunks::<4>() else {
        return false;
    };
    if output.len() < 8 || output.len() - 8 < input.len() {
        return false;
    }
    let pcm: Vec<f32> = chunks.iter().map(|&bytes| f32::from_le_bytes(bytes)).collect();
    let kept = speech_only(&pcm);
    let body_len = output.len() - 8;
    let (body, tail) = output.split_at_mut(body_len);
    if kept.len() * 4 > body.len() {
        return false;
    }
    for (dst, sample) in body.as_chunks_mut::<4>().0.iter_mut().zip(&kept) {
        *dst = sample.to_le_bytes();
    }
    tail.copy_from_slice(&(kept.len() as u64).to_le_bytes());
    true
}

fn vad_is_speaking(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (chunks, []) = input.as_chunks::<4>() else {
        return false;
    };
    let Ok(place) = <&mut [u8; 1]>::try_from(output) else {
        return false;
    };
    let pcm: Vec<f32> = chunks.iter().map(|&bytes| f32::from_le_bytes(bytes)).collect();
    place[0] = u8::from(is_speaking(&pcm));
    true
}

use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_speech_features::VoicePrepared;

fn voice_open(rate:u64,input:&[u8])->LoomBridgeAnswer {
    keep(|_|0, || {
        let (words,[])=input.as_chunks::<4>() else {return None;};
        let rate=usize::try_from(rate).ok()?;
        if words.len()!=VoicePrepared::coefficient_count(rate)? {return None;}
        let taps=words.iter().map(|&w|f32::from_ne_bytes(w)).collect();
        Some(Mutex::new(VoicePrepared::new(rate,taps)?))
    })
}

fn voice_output(id:u64,input:&[u8],channels:usize)->LoomBridgeAnswer {
    bytes(|| {
        if input.len() > (1<<20) {return None;}
        let object=find::<Mutex<VoicePrepared>>(id)?;
        let mut state=object.lock().ok()?;
        let mut samples=Vec::new();
        let ok=if channels==0 {input.is_empty() && state.finish(&mut samples)} else {state.append(input,channels,&mut samples)};
        if !ok {return None;}
        Some(samples.into_iter().flat_map(f32::to_ne_bytes).collect())
    })
}

fn voice_mono(id:u64,input:&[u8])->LoomBridgeAnswer {voice_output(id,input,1)}
fn voice_stereo(id:u64,input:&[u8])->LoomBridgeAnswer {voice_output(id,input,2)}
fn voice_finish(id:u64,input:&[u8])->LoomBridgeAnswer {voice_output(id,input,0)}

loom_bridge::border! {
    answer telegram_voice_transcription_open = voice_open;
    answer telegram_voice_transcription_mono = voice_mono;
    answer telegram_voice_transcription_stereo = voice_stereo;
    answer telegram_voice_transcription_finish = voice_finish;
}

loom_bridge::border! {
    fill telegram_speech_waveform_from_bitstream = waveform_from_bitstream;
    fill telegram_speech_waveform_make_bitstream = waveform_make_bitstream;
    fill telegram_speech_waveform_peaks = waveform_peaks;
    fill telegram_speech_sticker_layout = sticker_layout;
    fill telegram_speech_sticker_outline = sticker_outline;
    fill telegram_speech_vad_only = vad_only;
    fill telegram_speech_is_speaking = vad_is_speaking;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn speech_features_border_checks_lengths_and_values() {
        let mut samples = [0u8; 16];
        assert!(!waveform_from_bitstream(4, &[1, 2, 3, 4, 5], &mut samples));
        assert!(!waveform_from_bitstream(5, &[1, 2, 3, 4, 5], &mut [0; 15]));
        assert!(waveform_from_bitstream(5, &[1, 2, 3, 4, 5], &mut samples));
        let mut bits = [0u8; 5];
        assert!(!waveform_make_bitstream(u64::from(u32::MAX) + 1, &samples, &mut bits));
        assert!(!waveform_make_bitstream(31, &samples, &mut [0; 4]));
        assert!(waveform_make_bitstream(31, &samples, &mut bits));
        let mut peaks = [0u8; 16];
        assert!(!waveform_peaks(0, &samples, &mut []));
        assert!(!waveform_peaks(2, &samples, &mut [0; 15]));
        assert!(waveform_peaks(2, &samples, &mut peaks));
        let mut layout = [0u8; 24];
        let args = [300i64.to_le_bytes(), 600i64.to_le_bytes(), 512i64.to_le_bytes()].concat();
        assert!(!sticker_layout(2, &args, &mut layout));
        assert!(sticker_layout(1, &args, &mut layout));
        assert_eq!(i64::from_le_bytes(layout[16..24].try_into().unwrap()), 10);
        let head = [1u64.to_le_bytes(), 1u64.to_le_bytes(), 4u64.to_le_bytes()].concat();
        let px = [0u8, 0, 0, 255];
        let mut out_px = [0u8; 4];
        assert!(!sticker_outline(0, &[0; 23], &mut out_px));
        assert!(!sticker_outline(0, &[&head[..], &px[..]].concat(), &mut [0; 3]));
        assert!(sticker_outline(0, &[&head[..], &px[..]].concat(), &mut out_px));
        let pcm: Vec<u8> = [0.5f32; 480].iter().flat_map(|s| s.to_le_bytes()).collect();
        let mut vad_out = vec![0u8; pcm.len() + 8];
        assert!(!vad_only(0, &pcm[..3], &mut vad_out));
        assert!(!vad_only(0, &pcm, &mut [0; 7]));
        assert!(vad_only(0, &pcm, &mut vad_out));
        let mut speaking = [0u8; 1];
        assert!(!vad_is_speaking(0, &pcm[..3], &mut speaking));
        assert!(!vad_is_speaking(0, &pcm, &mut []));
        assert!(vad_is_speaking(0, &pcm, &mut speaking));
        assert_eq!(speaking[0], 1);
    }
}
