mod common;
use telegram_qr_placement::*;

const REL: f64 = 1e-6;

fn word(token: &str) -> f64 {
    if token == "nan" {
        f64::NAN
    } else {
        f64::from_bits(u64::from_str_radix(token, 16).expect("bits"))
    }
}

fn equal(a: f64, b: f64) -> bool {
    if a.is_nan() && b.is_nan() {
        return true;
    }
    if a.to_bits() == b.to_bits() {
        return true;
    }
    if a.is_nan() || b.is_nan() || a.is_infinite() || b.is_infinite() {
        return false;
    }
    a != 0.0 && b != 0.0 && (a - b).abs() <= REL * a.abs().max(b.abs())
}

#[test]
fn swift_answers() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        let answers: Vec<f64> = common::answer(input).split_whitespace().map(word).collect();
        let recorded: Vec<f64> = expected.split_whitespace().map(word).collect();
        assert_eq!(answers.len(), recorded.len(), "{input}");
        for (position, (answer, recorded)) in answers.iter().zip(&recorded).enumerate() {
            assert!(equal(*answer, *recorded), "{input} #{position}: {:016x} and {:016x}", answer.to_bits(), recorded.to_bits());
        }
        count += 1;
    }
    assert_eq!(count, 400);
}

#[test]
fn the_tolerance_keeps_infinities_and_zero_exact() {
    assert!(equal(1.0, 1.0));
    assert!(equal(1.0, 1.0 + 1e-10));
    assert!(!equal(1.0, 1.0 + 1e-4));
    assert!(!equal(1.0, f64::INFINITY));
    assert!(!equal(f64::INFINITY, -f64::INFINITY));
    assert!(equal(f64::INFINITY, f64::INFINITY));
    assert!(equal(-f64::INFINITY, -f64::INFINITY));
    assert!(!equal(-0.0, 0.0));
    assert!(equal(0.0, 0.0));
    assert!(equal(-0.0, -0.0));
    assert!(!equal(f64::NAN, 1.0));
    assert!(equal(f64::NAN, f64::NAN));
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
