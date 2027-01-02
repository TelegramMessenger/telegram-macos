use video_captions::{
    CaptionWord, Chunks, SAMPLE_RATE, cut_ne_bytes, cut_window, kept, recognized_range,
};

const RATE: f64 = SAMPLE_RATE as f64;
const SECOND: usize = SAMPLE_RATE as usize;

fn cut(boundary: f64, samples: &[f32], start: f64) -> f64 {
    let Some(range) = cut_window(boundary, samples.len(), start, RATE) else {
        return boundary;
    };
    let bytes: Vec<_> = samples[range.clone()]
        .iter()
        .flat_map(|sample| sample.to_ne_bytes())
        .collect();
    cut_ne_bytes(boundary, &bytes, range.start, start, RATE)
}

#[test]
fn a_video_is_split_into_30_second_chunks() {
    for (duration, count) in [(0.0, 1), (12.0, 1), (34.0, 1), (36.0, 2), (872.0, 29)] {
        assert_eq!(Chunks::new(duration).count(), count, "{duration} seconds");
    }
}

#[test]
fn a_time_has_its_chunk_and_a_chunk_its_sound() {
    let chunks = Chunks::new(100.0);
    assert_eq!(chunks.count(), 4);
    for (time, index) in [(-1.0, 0), (29.9, 0), (30.0, 1), (1000.0, 3), (f64::NAN, 0)] {
        assert_eq!(chunks.index(time), index, "at {time}");
    }
    assert_eq!(chunks.audio_range(0), 0.0..33.5);
    assert_eq!(chunks.audio_range(1), 26.5..63.5);
    assert_eq!(chunks.audio_range(3), 86.5..100.0);
}

#[test]
fn the_cut_is_the_quietest_place() {
    let mut samples = vec![0.5; 10 * SECOND];
    samples[(5.5 * RATE) as usize..(5.65 * RATE) as usize].fill(0.01);
    let quietest = cut(30.0, &samples, 24.5);
    assert!((30.04..=30.11).contains(&quietest), "{quietest}");

    let silence = cut(30.0, &vec![0.0; 10 * SECOND], 24.5);
    assert!((silence - 30.0).abs() <= 0.01, "{silence}");

    assert_eq!(cut(30.0, &[], 24.5), 30.0);
}

#[test]
fn the_recognized_part_has_the_overlap() {
    let length = 37 * SECOND;
    let (range, start) = recognized_range(length, 26.5, Some(30.5), Some(59.0), RATE);
    assert!((start - 29.0).abs() <= 1e-6, "{start}");
    assert!(
        (range.len() as f64 / RATE - 31.5).abs() <= 1e-3,
        "{range:?}"
    );
    let (range, start) = recognized_range(length, 0.0, None, Some(30.0), RATE);
    assert_eq!(start, 0.0);
    assert!(
        (range.len() as f64 / RATE - 31.5).abs() <= 1e-3,
        "{range:?}"
    );
}

#[test]
fn a_word_at_a_cut_is_kept_once() {
    let (_, next) = recognized_range(3 * SECOND, 26.5, Some(30.26), None, RATE);
    for (cut, start, end) in [(29.8, 29.7, 29.9), (30.26, next + 1.34, next + 1.66)] {
        let words = [-2.0, -1.0, 0.0, 1.0, 2.0].map(|offset| CaptionWord {
            text: "word",
            start: start + offset / RATE,
            end,
        });
        let before: Vec<_> = kept(&words, None, Some(cut)).copied().collect();
        let after: Vec<_> = kept(&words, Some(cut), None).copied().collect();
        assert_eq!(before, words[..2], "before {cut}");
        assert_eq!(after, words[2..], "after {cut}");
    }
}
