mod common;
use telegram_avatar_video::{
    FrameSequence, Geometry, ImageLookup, Kind, NonAsciiName, Rect, Requests, Size, Time, Transform, Trim, VideoRange,
};

#[test]
fn recorded_video_decisions() {
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
}

#[test]
fn first_frame_and_progress_are_relative_to_the_trim() {
    let seq = FrameSequence::new(7, 12, 60).unwrap();
    let frames: Vec<_> = seq.map(|f| (f.source, f.time.ticks, f.time.timescale, f.progress)).collect();
    assert_eq!(frames, [(7, 0, 30, 0.4), (9, 1, 30, 0.8), (11, 2, 30, 1.0)]);
    assert!(FrameSequence::new(-1, 1, 30).is_none());
    assert!(FrameSequence::new(0, 1, i64::MAX).is_none());
    assert_eq!(FrameSequence::new(0, i32::MAX, i64::from(i32::MAX)).unwrap().count(), 30);
}

#[test]
fn a_cover_cannot_go_before_the_first_tick() {
    let trim = Trim { start: 0.25, end: 0.75 };
    assert_eq!(VideoRange::new(0.08, trim, Some(1.0)).unwrap().thumbnail_ticks, 20);
    assert_eq!(VideoRange::new(1.0, trim, Some(1.0)).unwrap().thumbnail_ticks, 700);
    assert!(VideoRange::new(0.0009, trim, None).is_none());
    assert!(VideoRange::new(1.0, trim, Some(f64::INFINITY)).is_none());
}

#[test]
fn rotate_before_clipping_to_the_encoder_square() {
    let geometry = Geometry::new(
        Size { width: 640.0, height: 480.0 },
        Transform { m11: 0.0, m12: 1.0, m21: -1.0, m22: 0.0, tx: 500.0, ty: -20.0 },
    )
    .unwrap();
    let cropped = geometry
        .cropped(
            Rect { x: 24.0, y: 64.0, size: Size { width: 120.0, height: 112.0 } },
            Size { width: 240.0, height: 320.0 },
        )
        .unwrap();
    assert_eq!(cropped.size, Size { width: 224.0, height: 224.0 });
    assert_eq!((cropped.transform.tx, cropped.transform.ty), (432.0, -128.0));
}

#[test]
fn late_answers_cannot_replace_the_latest_preview() {
    let mut r = Requests::default();
    assert!(!r.is_latest(0, Kind::Preview));
    let old = r.begin(Kind::Preview).unwrap();
    let latest = r.begin(Kind::Preview).unwrap();
    assert!(!r.is_latest(old, Kind::Preview));
    assert!(r.is_latest(latest, Kind::Preview));
    r.stop().unwrap();
    assert!(!r.is_latest(latest, Kind::Preview));
}

#[test]
fn swift_keeps_non_ascii_image_names() {
    for name in
        ["videoAvatar:\u{301}cover", "videoAvatar:\u{200d}thumb:2", "videoAvatar:🌐", "videoAvatar:س", "é:cover"]
    {
        assert_eq!(ImageLookup::named(name, 3), Err(NonAsciiName));
    }
    assert!(ImageLookup::named("videoAvatar:thumb:\r\n1", 3).unwrap().image.unwrap().animated());
}

#[test]
fn trim_and_thumbnail_use_millisecond_timing() {
    let range = VideoRange::new(4.0, Trim { start: 0.25, end: 0.75 }, Some(1.0)).unwrap();
    assert_eq!(range.start(), 1.0);
    assert_eq!(range.end(), 3.0);
    assert_eq!(range.thumbnail_time(), 2.95);
    assert!((range.key_frame.unwrap() - 1.95).abs() <= 1e-9);
}

#[test]
fn fractional_millisecond_trim_matches_native_truncation() {
    let duration = 97.0 * 1001.0 / 30000.0;
    let range =
        VideoRange::new(duration, Trim { start: 0.0685 / duration, end: 0.9545 / duration }, Some(0.1335 / duration))
            .unwrap();
    assert_eq!(range.start(), 0.068);
    assert_eq!(range.end(), 0.954);
    assert_eq!(range.thumbnail_time(), 0.133);
    assert!((range.key_frame.unwrap() - 0.065).abs() <= 1e-12);
}

#[test]
fn fractional_duration_trim_matches_native_truncation() {
    let duration = 97.0 * 1001.0 / 30000.0;
    let range = VideoRange::new(duration, Trim { start: 0.0685, end: 0.9545 }, Some(0.1335)).unwrap();
    assert_eq!((range.start_ticks, range.end_ticks, range.thumbnail_ticks), (221, 3089, 432));
    assert!((range.key_frame.unwrap() - 0.211).abs() <= 1e-12);
}

#[test]
fn millisecond_ticks_survive_double_round_trip() {
    let range = VideoRange::new(4.0, Trim { start: 1.0015 / 4.0, end: 2.0035 / 4.0 }, Some(1.0035 / 4.0)).unwrap();
    assert_eq!((range.start_ticks, range.end_ticks, range.thumbnail_ticks), (1001, 2003, 1003));
    assert_eq!(VideoRange::new(4.0, Trim { start: 0.0, end: 1.0 }, None).unwrap().key_frame, None);
}

#[test]
fn cover_cannot_fall_before_trim_start_after_tick_conversion() {
    let range = VideoRange::new(4.0, Trim { start: 1.0015 / 4.0, end: 0.75 }, Some(0.0)).unwrap();
    assert_eq!(range.start_ticks, 1001);
    assert_eq!(range.thumbnail_ticks, range.start_ticks);
    assert_eq!(range.key_frame, Some(0.0));
}

#[test]
fn short_trim_uses_its_first_tick_even_for_a_late_cover() {
    let range = VideoRange::new(4.0, Trim { start: 1.0015 / 4.0, end: 1.0255 / 4.0 }, Some(1.0)).unwrap();
    assert_eq!(range.start_ticks, 1001);
    assert_eq!(range.end_ticks, 1025);
    assert_eq!(range.thumbnail_ticks, range.start_ticks);
    assert_eq!(range.key_frame, Some(0.0));
}

#[test]
fn cover_at_the_end_keeps_exactly_fifty_milliseconds_of_padding() {
    let range = VideoRange::new(4.0, Trim { start: 0.05, end: 1.0515 / 4.0 }, Some(f64::MAX)).unwrap();
    assert_eq!(range.end_ticks, 1051);
    assert_eq!(range.thumbnail_ticks, 1001);
    assert_eq!(range.key_frame, Some(0.801));
}

#[test]
fn invalid_or_sub_millisecond_trim_is_rejected() {
    let trim = Trim { start: 0.0, end: 1.0 };
    assert!(VideoRange::new(0.0001, trim, None).is_none());
    assert!(VideoRange::new(f64::INFINITY, trim, None).is_none());
    assert!(VideoRange::new(1.0, trim, Some(f64::NAN)).is_none());
}

#[test]
fn invalid_frame_ranges_are_rejected() {
    for (start, end, fps) in
        [(-1, 10, 30), (10, 10, 30), (11, 10, 30), (0, 10, 0), (0, 10, -30), (0, 10, i64::from(i32::MAX) + 1)]
    {
        assert!(FrameSequence::new(start, end, fps).is_none(), "{start}..{end} at {fps}");
    }
}

#[test]
fn selects_frames_from_trim_start() {
    let cases: [(i32, i32, i64, &[i32], i32); 6] = [
        (0, 1, 30, &[0], 30),
        (7, 8, 60, &[7], 30),
        (10, 14, 24, &[10, 11, 12, 13], 24),
        (10, 17, 60, &[10, 12, 14, 16], 30),
        (i32::MAX - 4, i32::MAX, 60, &[i32::MAX - 4, i32::MAX - 2], 30),
        (5, 11, 50, &[5, 6, 8, 10], 30),
    ];
    for (start, end, fps, frames, timescale) in cases {
        let mut sequence = FrameSequence::new(start, end, fps).unwrap();
        assert_eq!(sequence.duration(), Time { ticks: i64::from(end - start), timescale: fps as i32 });
        let mut progress = 0.0;
        for (tick, &source) in frames.iter().enumerate() {
            let sample = sequence.next().unwrap();
            assert_eq!(Some(sample), sequence.frame(tick as i64));
            assert_eq!(sample.source, source);
            assert_eq!(sample.time, Time { ticks: tick as i64, timescale });
            assert!(sample.progress > progress);
            progress = sample.progress;
        }
        assert_eq!(progress, 1.0);
        assert!(sequence.frame(frames.len() as i64).is_none());
        assert!(sequence.next().is_none());
        assert!(sequence.next().is_none());
    }
}
