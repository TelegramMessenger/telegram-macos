use telegram_media_mix::{Clip, MovieBlock, Track};

const SECOND: i64 = 705_600_000;

#[test]
fn the_filter_reads_both_sides_of_the_cut() {
    let track = Track::new(24000, 48000, 1, 1).unwrap();
    let clip = Clip { track: &track, span: 0..SECOND, source: 0, volume: 1.0 };
    let block = MovieBlock { start: 0, frames: 8, rate: 48000, channels: 1 };
    assert_eq!(block.input(&clip), Some(-15..20));
    let samples: Vec<_> = (0..35).map(|i| ((i * 37) % 101 - 50) as f32 / 64.0).collect();
    let mut bytes = [0; 16];
    block.write(&[(clip, &samples)], &mut bytes).unwrap();
    assert_eq!(bytes, [0, 0, 52, 66, 18, 75, 96, 15, 241, 199, 245, 197, 225, 22, 162, 101]);
}

#[test]
fn clipping_and_rounding_match_swift() {
    let track = Track::new(48000, 48000, 1, 1).unwrap();
    let clip = Clip { track: &track, span: 0..SECOND, source: 0, volume: 1.0 };
    let block = MovieBlock { start: 0, frames: 8, rate: 48000, channels: 1 };
    let half = 0.5 / 32768.0;
    let input = [f32::NEG_INFINITY, -1.0, -half, 0.0, half, 1.0, f32::INFINITY, f32::NAN];
    let mut bytes = [0; 16];
    block.write(&[(clip, &input)], &mut bytes).unwrap();
    assert_eq!(bytes, [0, 128, 0, 128, 255, 255, 0, 0, 1, 0, 255, 127, 255, 127, 255, 127]);
}

#[test]
fn overlapping_clips_share_only_the_frames_inside_the_block() {
    let track = Track::new(48000, 48000, 1, 2).unwrap();
    let step = SECOND / 48000;
    let block = MovieBlock { start: 2, frames: 4, rate: 48000, channels: 2 };
    let a = Clip { track: &track, span: 0..4 * step, source: step, volume: 0.5 };
    let b = Clip { track: &track, span: 3 * step..5 * step, source: 0, volume: 0.25 };
    assert_eq!(block.input(&a), Some(3..5));
    assert_eq!(block.input(&b), Some(0..2));
    let mut bytes = [9; 16];
    block.write(&[(a, &[1.0, 1.0]), (b, &[1.0, -1.0])], &mut bytes).unwrap();
    assert_eq!(bytes, [0, 64, 0, 64, 0, 96, 0, 96, 0, 224, 0, 224, 0, 0, 0, 0]);
}

#[test]
fn a_bad_second_clip_never_publishes_the_first() {
    let track = Track::new(48000, 48000, 1, 1).unwrap();
    let clip = || Clip { track: &track, span: 0..SECOND, source: 0, volume: 1.0 };
    let block = MovieBlock { start: 0, frames: 1, rate: 48000, channels: 1 };
    let mut bytes = [3; 2];
    assert!(block.write(&[(clip(), &[1.0]), (clip(), &[])], &mut bytes).is_none());
    assert_eq!(bytes, [3; 2]);
    assert!(block.input(&Clip { source: i64::MAX, ..clip() }).is_none());
    assert!(MovieBlock { rate: 44100, ..block }.input(&clip()).is_none());
    assert!(MovieBlock { channels: 2, ..block }.input(&clip()).is_none());
    assert!(MovieBlock { start: usize::MAX, ..block }.input(&clip()).is_none());
    assert!(MovieBlock { frames: 8193, ..block }.input(&clip()).is_none());
    assert!(MovieBlock { frames: 0, ..block }.input(&clip()).is_none());
}
