const FRAME: usize = 480;
const PADDING: usize = 7;

pub fn speech_only(pcm: &[f32]) -> Option<Vec<f32>> {
    let energies: Vec<f32> = pcm
        .chunks(FRAME)
        .map(|frame| {
            let energy = frame.iter().fold(0.0f32, |sum, sample| sum + sample * sample) / frame.len() as f32;
            10.0 * (energy + 1e-12).log10()
        })
        .collect();
    if energies.iter().any(|energy| energy.is_nan()) {
        return None;
    }
    let mut result = Vec::new();
    if energies.is_empty() {
        return Some(result);
    }
    let mut sorted = energies.clone();
    let tenth = sorted.len() / 10;
    let (_, &mut quiet, _) = sorted.select_nth_unstable_by(tenth, f32::total_cmp);
    let threshold = if quiet + 12.0 >= -55.0 { quiet + 12.0 } else { -55.0 };
    let mut through = 0;
    for (frame, _) in energies.iter().enumerate().filter(|&(_, &energy)| energy > threshold) {
        let lower = through.max(frame.saturating_sub(PADDING) * FRAME);
        let upper = pcm.len().min((frame + PADDING + 1) * FRAME);
        if lower < upper {
            result.extend_from_slice(&pcm[lower..upper]);
            through = upper;
        }
    }
    Some(result)
}
