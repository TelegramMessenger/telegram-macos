mod common;
use telegram_avatar_video::{
    FrameSequence, Geometry, ImageLookup, Kind, NonAsciiName, Rect, Requests, Size, Transform, Trim, VideoRange,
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
