mod common;
use telegram_qr_placement::*;

#[test]
fn swift_answers() {
    let lines = include_str!("swift.txt");
    assert_eq!(lines.lines().count(), 400);
    for line in lines.lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
}

#[test]
fn half_a_point_changes_the_export() {
    assert_eq!(Canvas::STORY.pixels(), [1080.0, 1920.0]);
    let size = card_size(true);
    let r = Rect::screen([400.0, 800.0], size, true);
    assert_eq!(r.export([400.49, 800.0], size, [400.0, 800.0]), r);
    assert_ne!(r.export([400.5, 800.0], size, [400.0, 800.0]), r);
}

#[test]
fn catching_a_glide_keeps_the_offset_and_stretch() {
    let mut p = Pan::default();
    p.update([1.0; 2]);
    p.end([1.0; 2], [1.0; 2], 0.0);
    assert_eq!(p.offset(0.0), [0.0; 2]);
    p.begin(0.0);
    p.end([10.0; 2], [9000.0, -5000.0], 0.0);
    assert_eq!(p.offset(20.0), [10.0 + 2600.0 * 0.35, 10.0 - 2600.0 * 0.35]);
    let offset = p.offset(0.2);
    let stretch = p.stretch(0.2);
    p.begin(0.2);
    p.begin(0.4);
    assert_eq!(p.offset(0.5), offset);
    assert_eq!(p.stretch(0.5), stretch);
}

#[test]
fn drift_skips_large_gaps_and_keeps_recent_samples() {
    let mut d = Drift::default();
    assert_eq!(d.sample(0.0), Sample::default());
    assert_eq!(d.path(601.0), [0.0; 2]);
    assert_eq!(d.flow(0.0, [1.0; 2]), [0.0; 2]);
    assert_eq!(d.flow(0.5, [1.0; 2]), [0.0; 2]);
    for i in 0..=10 {
        let time = i as f64 / 16.0;
        d.record(Sample { time, path: [time; 2], flow: [0.0; 2] });
    }
    assert_eq!(d.sample(0.0).time, 0.5);
    assert_eq!(d.sample(0.55).path, [0.55; 2]);
}
