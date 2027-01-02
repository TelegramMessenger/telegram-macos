use std::f64::consts::PI;
use telegram_music_beats::{Features, HOP, LENGTH};

const RATE: f64 = 44100.0;

fn tone(count: usize) -> Vec<f32> {
    (0..count)
        .map(|index| {
            let time = index as f64 / RATE;
            (0.5 * (2.0 * PI * 100.0 * time).sin() + 0.25 * (2.0 * PI * 3000.0 * time).sin()) as f32
        })
        .collect()
}

fn noise(count: usize) -> Vec<f32> {
    let mut state = 11u64;
    (0..count)
        .map(|_| {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (state >> 44) as f32 / 524288.0 - 1.0
        })
        .collect()
}

fn close(actual: f64, expected: f64, tolerance: f64) {
    assert!((actual - expected).abs() <= tolerance, "{actual} != {expected} (tolerance {tolerance})");
}

#[test]
fn matches_the_accelerate_implementation() {
    let mut features = Features::new(RATE).unwrap();
    let frames = features.append(&tone(8192));
    assert_eq!(frames.len(), 13);
    for (index, bass, level, flux) in [
        (0, 60.20567, 61.175034, 70.88157),
        (1, 60.2058, 61.17515, 0.76823574),
        (7, 60.205784, 61.175137, 0.8577221),
        (12, 60.205635, 61.175003, 0.33742282),
    ] {
        let frame = frames[index];
        close(frame.time, (index * HOP) as f64 / RATE, 1e-9);
        close(f64::from(frame.bass), bass, 0.001);
        close(f64::from(frame.level), level, 0.001);
        close(f64::from(frame.flux), flux, 0.01);
    }
    close(features.next_time(), 8192.0 / RATE, 1e-9);
}

#[test]
fn mixes_channels_and_does_not_depend_on_the_chunks() {
    let stereo: Vec<_> = tone(20000).into_iter().flat_map(|sample| [(sample * 32000.0) as i16, 0]).collect();
    let mut whole = Features::new(RATE).unwrap();
    let mut split = Features::new(RATE).unwrap();
    let frames = whole.append_whole(&stereo, 2);
    let parts: Vec<_> = stereo.chunks(1234).flat_map(|chunk| split.append_whole(chunk, 2)).collect();
    assert_eq!(frames, parts);
    assert_eq!(frames.len(), 36);
    close(f64::from(frames[3].bass), 60.2058 + 20.0 * (32000.0_f64 / 65536.0).log10(), 0.01);
}

#[test]
fn keeps_no_more_than_it_needs_and_starts_over() {
    let mut features = Features::new(RATE).unwrap();
    let samples = tone(8192);
    for _ in 0..40 {
        features.append(&samples);
    }
    assert!(features.buffered() < 65536 + LENGTH + 8192);
    close(features.next_time(), 40.0 * 8192.0 / RATE, 1e-6);
    features.reset(3.0);
    assert_eq!(features.buffered(), 0);
    let first = features.append(&tone(2048));
    assert_eq!(first.iter().map(|frame| frame.time).collect::<Vec<_>>(), [3.0]);
    assert!(Features::new(0.0).is_none());
}

#[test]
fn matches_a_direct_transform_at_every_sample_rate() {
    let windowed: Vec<_> = noise(LENGTH)
        .into_iter()
        .enumerate()
        .map(|(index, sample)| {
            let angle = 2.0 * PI * index as f64 / LENGTH as f64;
            f64::from(sample) * (2.0_f64 / 3.0).sqrt() * (1.0 - angle.cos())
        })
        .collect();
    let powers: Vec<_> = (0..LENGTH / 2)
        .map(|bin| {
            let (mut real, mut imaginary) = (0.0, 0.0);
            for (index, sample) in windowed.iter().enumerate() {
                let angle = 2.0 * PI * (bin * index % LENGTH) as f64 / LENGTH as f64;
                real += sample * angle.cos();
                imaginary += sample * angle.sin();
            }
            4.0 * (real * real + imaginary * imaginary)
        })
        .collect();
    let samples = noise(LENGTH);
    for rate in [8000.0, 22050.0, 44100.0, 96000.0, 192000.0] {
        let frames = Features::new(rate).unwrap().append(&samples);
        assert_eq!(frames.len(), 1);
        let hertz = rate / LENGTH as f64;
        let top = ((9000.0 / hertz) as usize).min(LENGTH / 2 - 1);
        let bass: f64 = powers[((30.0 / hertz) as usize).max(1)..=((160.0 / hertz) as usize).max(2)].iter().sum();
        let level: f64 = powers[1..=top].iter().sum();
        let flux: f64 = powers[1..=top].iter().map(|power| power.sqrt().ln_1p()).sum();
        close(f64::from(frames[0].bass), 10.0 * bass.log10(), 0.001);
        close(f64::from(frames[0].level), 10.0 * level.log10(), 0.001);
        close(f64::from(frames[0].flux), flux, flux * 0.00001);
    }
}
