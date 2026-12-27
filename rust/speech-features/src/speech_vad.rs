pub const FRAME_SIZE: usize = 480;
pub const PADDING_FRAMES: usize = 7;
pub const RMS_THRESHOLD: f32 = 400.0 / 32768.0;

pub fn speech_rms(pcm: &[f32]) -> f32 {
    if pcm.is_empty() {
        return 0.0;
    }
    let mut sum = 0.0_f32;
    for &sample in pcm {
        sum += sample * sample;
    }
    (sum / (pcm.len() as f32)).sqrt()
}

pub fn is_speaking(pcm: &[f32]) -> bool {
    !pcm.is_empty() && speech_rms(pcm) >= RMS_THRESHOLD
}

pub fn speech_only(pcm: &[f32]) -> Vec<f32> {
    if pcm.is_empty() {
        return Vec::new();
    }
    let frame_count = pcm.len().div_ceil(FRAME_SIZE);
    let mut energies = Vec::with_capacity(frame_count);
    for frame in pcm.chunks(FRAME_SIZE) {
        let mut sum = 0.0_f32;
        for &sample in frame {
            sum += sample * sample;
        }
        let energy = sum / (frame.len() as f32);
        let level = 10.0_f32 * (energy + 1e-12_f32).log10();
        energies.push(if level.is_nan() { f32::NAN } else { level });
    }
    let kth = energies.len() / 10;
    let mut scratch = energies.clone();
    let (_, p10, _) = scratch.select_nth_unstable_by(kth, f32::total_cmp);
    let threshold = (-55.0_f32).max(*p10 + 12.0_f32);
    let mut total_len = 0_usize;
    let mut appended_through = 0_usize;
    for (frame, &energy) in energies.iter().enumerate() {
        if energy > threshold {
            let lower = appended_through.max(frame.saturating_sub(PADDING_FRAMES) * FRAME_SIZE);
            let upper = pcm.len().min((frame + PADDING_FRAMES + 1) * FRAME_SIZE);
            if lower < upper {
                total_len += upper - lower;
                appended_through = upper;
            }
        }
    }
    let mut result = Vec::with_capacity(total_len);
    appended_through = 0;
    for (frame, &energy) in energies.iter().enumerate() {
        if energy > threshold {
            let lower = appended_through.max(frame.saturating_sub(PADDING_FRAMES) * FRAME_SIZE);
            let upper = pcm.len().min((frame + PADDING_FRAMES + 1) * FRAME_SIZE);
            if lower < upper {
                result.extend_from_slice(&pcm[lower..upper]);
                appended_through = upper;
            }
        }
    }
    result
}
