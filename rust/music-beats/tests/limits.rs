use telegram_music_beats::{Beats, Features, Frame, HOP, LENGTH};

const RATE: f64 = 44100.0 / HOP as f64;

fn clicks(count: usize, every: usize) -> Vec<Frame> {
    let frame = |index: usize| {
        let since = (index % every) as f32;
        Frame { time: index as f64 / RATE, bass: 40.0 - since, level: 50.0 - since, flux: 90.0 / (1.0 + since * since) }
    };
    (0..count).map(frame).collect()
}

#[test]
fn refuses_a_rate_that_is_no_rate() {
    assert!(Features::new(0.0).is_none());
    assert!(Features::new(-1.0).is_none());
    assert!(Features::new(f64::NAN).is_none());
}

#[test]
fn takes_any_sound_in_any_parts() {
    for rate in [1e-3, 1.0, 8000.0, 1e9, f64::MAX] {
        let mut features = Features::new(rate).unwrap();
        assert!(features.append_whole(&[i16::MIN; 100], 0).is_empty());
        assert!(features.append_whole(&[i16::MAX; 100], 101).is_empty());
        assert_eq!(features.buffered(), 0);
        assert_eq!(features.append_whole(&[i16::MIN; LENGTH * 2 + 1], 2).len(), 1);
    }
}

#[test]
fn keeps_no_more_than_it_needs() {
    let mut features = Features::new(44100.0).unwrap();
    for _ in 0..40 {
        features.append(&[0.25; 8192]);
    }
    assert!(features.buffered() < 65536 + LENGTH + 8192);
    assert!((features.next_time() - 40.0 * 8192.0 / 44100.0).abs() < 1e-6);
    features.reset(3.0);
    assert_eq!(features.buffered(), 0);
    assert_eq!(features.append(&[0.0; LENGTH])[0].time, 3.0);
}

#[test]
fn finds_the_beat_and_forgets_it_after_a_jump() {
    let mut beats = Beats::new(RATE);
    let mut frames = clicks(3000, 43);
    beats.append(&frames);
    assert!((beats.tempo().unwrap() - 60.0 * RATE / 43.0).abs() < 0.5);
    let last = frames[2999].time;
    assert!(beats.sample(last - 1.0).is_some_and(|pulse| pulse.recent.iter().all(Option::is_some)));
    for unknown in [-1.0, last - 30.0, last, last + 1.0, f64::MAX, f64::NAN] {
        assert!(beats.sample(unknown).is_none());
    }
    frames.truncate(1);
    beats.append(&frames);
    assert!(beats.tempo().is_none() && beats.sample(last - 1.0).is_none());
}

#[test]
fn silence_has_no_beat() {
    let mut beats = Beats::new(RATE);
    let silent = |index: usize| Frame { time: index as f64 / RATE, bass: -60.0, level: -60.0, flux: 0.0 };
    beats.append(&(0..3000).map(silent).collect::<Vec<_>>());
    assert!(beats.tempo().is_none() && beats.sample(20.0).is_none());
}

#[test]
fn a_silent_window_stops_the_previous_beat() {
    let mut features = Features::new(44100.0).unwrap();
    let mut beats = Beats::new(RATE);
    let mut clicks = vec![0i16; 6 * 44100 * 2];
    for half_second in clicks.chunks_exact_mut(22050 * 2) {
        half_second[..2].fill(16384);
    }
    let silence = vec![0i16; 44100 * 2];
    beats.append(&features.append_whole(&clicks, 2));
    assert!(beats.sample(5.0).is_some());
    beats.append(&features.append_whole(&silence, 2));
    assert!(beats.tempo().is_some());
    for _ in 1..12 {
        beats.append(&features.append_whole(&silence, 2));
    }
    assert_eq!(beats.sample(17.0), None);
    assert_eq!(beats.tempo(), None);
    beats.append(&features.append_whole(&clicks, 2));
    assert!(beats.sample(23.0).is_some());
}

#[test]
fn one_long_append_keeps_its_clock_and_finishes_a_pending_window() {
    let rate = 44100.0;
    let start = 2.125;
    let pcm: Vec<_> = (0..150_001).map(|i| (i as i16).wrapping_mul(193)).collect();
    let mono: Vec<_> =
        pcm.as_chunks::<2>().0.iter().map(|&[left, right]| (f32::from(left) + f32::from(right)) / 65536.0).collect();
    let mut reference = Features::new(rate).unwrap();
    let mut stereo = Features::new(rate).unwrap();
    reference.reset(start);
    stereo.reset(start);
    let first = 2 * (LENGTH - 1);
    assert!(stereo.append_whole(&pcm[..first], 2).is_empty());
    let frames = stereo.append_whole(&pcm[first..], 2);
    assert_eq!(frames, reference.append(&mono));
    assert_eq!(frames.len(), (mono.len() - LENGTH) / HOP + 1);
    for (index, frame) in frames.iter().enumerate() {
        assert_eq!(frame.time, start + (index * HOP) as f64 / rate);
    }
    assert_eq!(stereo.buffered(), mono.len() - frames.len() * HOP);
    assert_eq!(stereo.append_whole(&pcm[..LENGTH], 1), reference.append_whole(&pcm[..LENGTH], 1));
}

fn tone(count: usize) -> Vec<f32> {
    use std::f64::consts::TAU;
    (0..count)
        .map(|index| {
            let time = index as f64 / 44100.0;
            (0.5 * (TAU * 100.0 * time).sin() + 0.25 * (TAU * 3000.0 * time).sin()) as f32
        })
        .collect()
}

#[test]
fn tone_matches_accelerate() {
    let mut features = Features::new(44100.0).unwrap();
    let frames = features.append(&tone(8192));
    assert_eq!(frames.len(), 13);
    for (index, bass, level, flux) in [
        (0, 60.20567, 61.175034, 70.88157),
        (1, 60.2058, 61.17515, 0.76823574),
        (7, 60.205784, 61.175137, 0.8577221),
        (12, 60.205635, 61.175003, 0.33742282),
    ] {
        let frame = frames[index];
        assert!((frame.time - (index * 512) as f64 / 44100.0).abs() <= 1e-9);
        assert!((frame.bass - bass).abs() <= 0.001);
        assert!((frame.level - level).abs() <= 0.001);
        assert!((frame.flux - flux).abs() <= 0.01);
    }
    assert!((features.next_time() - 8192.0 / 44100.0).abs() <= 1e-9);
}

#[test]
fn tone_mixes_channels_independently_of_chunks() {
    let stereo: Vec<_> = tone(20000).into_iter().flat_map(|sample| [(sample * 32000.0) as i16, 0]).collect();
    let frames = Features::new(44100.0).unwrap().append_whole(&stereo, 2);
    let mut split = Features::new(44100.0).unwrap();
    let parts: Vec<_> = stereo.chunks(1234).flat_map(|chunk| split.append_whole(chunk, 2)).collect();
    assert_eq!(frames, parts);
    assert_eq!(frames.len(), 36);
    let expected = 60.2058 + 20.0 * (32000.0_f32 / 65536.0).log10();
    assert!((frames[3].bass - expected).abs() <= 0.01);
}

#[test]
fn tone_buffer_stays_bounded_and_resets() {
    let mut features = Features::new(44100.0).unwrap();
    let samples = tone(8192);
    for _ in 0..40 {
        features.append(&samples);
    }
    assert!(features.buffered() < 65536 + 2048 + 8192);
    assert!((features.next_time() - 40.0 * 8192.0 / 44100.0).abs() <= 1e-6);
    features.reset(3.0);
    assert_eq!(features.buffered(), 0);
    let frames = features.append(&samples[..2048]);
    assert_eq!(frames.iter().map(|frame| frame.time).collect::<Vec<_>>(), [3.0]);
    assert!(Features::new(0.0).is_none());
}

#[test]
fn spectrum_matches_direct_transform_at_every_sample_rate() {
    use std::f64::consts::TAU;
    let mut state = 11_u64;
    let samples: Vec<_> = (0..2048)
        .map(|_| {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (state >> 44) as f32 / 524288.0 - 1.0
        })
        .collect();
    let windowed: Vec<_> = samples
        .iter()
        .enumerate()
        .map(|(index, &sample)| {
            let angle = TAU * index as f64 / 2048.0;
            f64::from(sample) * (2.0_f64 / 3.0).sqrt() * (1.0 - angle.cos())
        })
        .collect();
    let powers: Vec<_> = (0..1024)
        .map(|bin| {
            let (mut real, mut imaginary) = (0.0, 0.0);
            for (index, sample) in windowed.iter().enumerate() {
                let angle = TAU * (bin * index % 2048) as f64 / 2048.0;
                real += sample * angle.cos();
                imaginary += sample * angle.sin();
            }
            4.0 * (real * real + imaginary * imaginary)
        })
        .collect();
    for rate in [8000.0, 22050.0, 44100.0, 96000.0, 192000.0] {
        let frames = Features::new(rate).unwrap().append(&samples);
        assert_eq!(frames.len(), 1);
        let hertz = rate / 2048.0;
        let top = ((9000.0 / hertz) as usize).min(1023);
        let bass = powers[((30.0 / hertz) as usize).max(1)..=((160.0 / hertz) as usize).max(2)].iter().sum::<f64>();
        let level = powers[1..=top].iter().sum::<f64>();
        let flux = powers[1..=top].iter().map(|power| power.sqrt().ln_1p()).sum::<f64>();
        assert!((f64::from(frames[0].bass) - 10.0 * bass.log10()).abs() <= 0.001);
        assert!((f64::from(frames[0].level) - 10.0 * level.log10()).abs() <= 0.001);
        assert!((f64::from(frames[0].flux) - flux).abs() <= flux * 0.00001);
    }
}
