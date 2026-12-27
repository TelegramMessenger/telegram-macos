use crate::parts;
use std::ops::Range;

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

const IN_STEP: usize = 8;
const FRAMES_IN_A_PART: usize = 256;
const SAMPLES_IN_A_PART: usize = 1 << 18;
const WORTH_THREADS: usize = 1 << 20;

pub fn speech_only(pcm: &[f32]) -> Vec<f32> {
    if pcm.is_empty() {
        return Vec::new();
    }
    let energies = levels(pcm);
    let kth = energies.len() / 10;
    let mut scratch = energies.clone();
    let (_, p10, _) = scratch.select_nth_unstable_by(kth, f32::total_cmp);
    let threshold = (-55.0_f32).max(*p10 + 12.0_f32);
    let mut kept: Vec<Range<usize>> = Vec::new();
    let mut appended_through = 0_usize;
    for (frame, &energy) in energies.iter().enumerate() {
        if energy > threshold {
            let lower = appended_through.max(frame.saturating_sub(PADDING_FRAMES) * FRAME_SIZE);
            let upper = pcm.len().min((frame + PADDING_FRAMES + 1) * FRAME_SIZE);
            if lower < upper {
                match kept.last_mut() {
                    Some(last) if last.end == lower => last.end = upper,
                    _ => kept.push(lower..upper),
                }
                appended_through = upper;
            }
        }
    }
    joined(pcm, &kept)
}

fn levels(pcm: &[f32]) -> Vec<f32> {
    let mut levels = vec![0.0; pcm.len().div_ceil(FRAME_SIZE)];
    let fill = |(frames, levels): (&[f32], &mut [f32])| {
        let (together, rest) = frames.as_chunks::<{ IN_STEP * FRAME_SIZE }>();
        let mut places = levels.chunks_mut(IN_STEP);
        for (block, places) in together.iter().zip(places.by_ref()) {
            let (lanes, _) = block.as_chunks::<FRAME_SIZE>();
            let mut sums = [0.0_f32; IN_STEP];
            for place in 0..FRAME_SIZE {
                for (sum, lane) in sums.iter_mut().zip(lanes) {
                    *sum += lane[place] * lane[place];
                }
            }
            for (place, sum) in places.iter_mut().zip(sums) {
                *place = level(sum, FRAME_SIZE);
            }
        }
        for (frame, place) in rest.chunks(FRAME_SIZE).zip(places.flatten()) {
            let mut sum = 0.0_f32;
            for &sample in frame {
                sum += sample * sample;
            }
            *place = level(sum, frame.len());
        }
    };
    if pcm.len() < WORTH_THREADS {
        fill((pcm, &mut levels));
    } else {
        let parts = pcm.chunks(FRAMES_IN_A_PART * FRAME_SIZE).zip(levels.chunks_mut(FRAMES_IN_A_PART));
        parts::share(parts.collect::<Vec<_>>().into_iter(), fill);
    }
    levels
}

fn level(sum: f32, count: usize) -> f32 {
    let energy = sum / (count as f32);
    let level = 10.0_f32 * (energy + 1e-12_f32).log10();
    if level.is_nan() { f32::NAN } else { level }
}

fn joined(pcm: &[f32], kept: &[Range<usize>]) -> Vec<f32> {
    let length = kept.iter().map(Range::len).sum();
    if length < WORTH_THREADS {
        let mut result = Vec::with_capacity(length);
        for range in kept {
            result.extend_from_slice(&pcm[range.clone()]);
        }
        return result;
    }
    let mut result = vec![0.0; length];
    let mut rest = result.as_mut_slice();
    let mut copies = Vec::new();
    for range in kept {
        for source in pcm[range.clone()].chunks(SAMPLES_IN_A_PART) {
            let (target, later) = rest.split_at_mut(source.len());
            copies.push((source, target));
            rest = later;
        }
    }
    parts::share(copies.into_iter(), |(source, target)| target.copy_from_slice(source));
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::parts::tests::with_threads;

    fn recording(length: usize) -> Vec<f32> {
        (0..length)
            .map(|at| match (at / 7_001 % 3, at % 1_000_003) {
                (_, 999_999) => f32::NAN,
                (0, _) => 0.0001 * (at % 13) as f32 / 13.0,
                _ => (at % 101) as f32 / 101.0 - 0.5,
            })
            .collect()
    }

    fn one_by_one(pcm: &[f32]) -> Vec<f32> {
        pcm.chunks(FRAME_SIZE)
            .map(|frame| level(frame.iter().fold(0.0, |sum, sample| sum + sample * sample), frame.len()))
            .collect()
    }

    fn bits(values: &[f32]) -> Vec<u32> {
        values.iter().map(|value| value.to_bits()).collect()
    }

    #[test]
    fn frames_summed_together_and_on_threads_are_the_same() {
        for length in [1, 479, 480, 3840, 3841, 9000, WORTH_THREADS - 1, WORTH_THREADS, 2 * WORTH_THREADS + 4321] {
            let pcm = recording(length);
            let expected = bits(&one_by_one(&pcm));
            let whole = bits(&with_threads(0, || speech_only(&pcm)));
            for threads in [0, 1, 3, 8] {
                assert!(bits(&with_threads(threads, || levels(&pcm))) == expected, "{length} {threads}");
                assert!(bits(&with_threads(threads, || speech_only(&pcm))) == whole, "{length} {threads}");
            }
        }
    }

    #[test]
    fn long_pieces_are_joined_in_order() {
        let pcm = recording(3 * WORTH_THREADS);
        let kept = [5..WORTH_THREADS + 7, WORTH_THREADS + 100..pcm.len() - 3];
        let expected: Vec<f32> = kept.iter().flat_map(|range| pcm[range.clone()].to_vec()).collect();
        for threads in [0, 2, 8] {
            assert!(bits(&with_threads(threads, || joined(&pcm, &kept))) == bits(&expected), "{threads} threads");
        }
    }
}
