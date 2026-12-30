mod common;

use telegram_qr_placement::*;

const REL: f64 = 1e-6;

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
        let answers = common::answer(&common::numbers(input.split(' ')));
        let recorded: Vec<f64> = common::numbers(expected.split(' '));
        let recorded = [&recorded[..8], &recorded[10..]].concat();
        assert_eq!(answers.len(), recorded.len(), "{input}");
        for (position, (answer, recorded)) in answers.iter().zip(&recorded).enumerate() {
            assert!(
                equal(*answer, *recorded),
                "{input} #{position}: {:016x} and {:016x}",
                answer.to_bits(),
                recorded.to_bits()
            );
        }
        count += 1;
    }
    assert_eq!(count, 400);
}

#[test]
fn a_page_moves_as_the_recorded_answers_of_swift() {
    let (mut runner, mut found, mut checked) = (common::Runner::default(), Vec::new(), 0);
    for line in include_str!("pages.txt").lines() {
        let Some(answer) = line.strip_prefix("> ") else {
            found = runner.run(line);
            continue;
        };
        let (name, words) = answer.split_once(' ').unwrap();
        let recorded = common::numbers(words.split(' '));
        let pairs: Vec<_> = if name == "gifts" {
            let expected = common::placed(&recorded);
            assert_eq!(found.len(), expected.len());
            found.iter().cloned().zip(expected).collect()
        } else {
            let number = if name == "sprite" { recorded[0] as usize } else { 0 };
            let answer = found.iter().filter(|answer| answer.0 == name).nth(number).unwrap();
            vec![(answer.clone(), (answer.0, recorded))]
        };
        for ((name, found), (expected_name, expected)) in pairs {
            assert_eq!((name, found.len()), (expected_name, expected.len()));
            for (found, expected) in found.iter().zip(&expected) {
                assert!(equal(*found, *expected), "{answer}: {found} {expected}");
            }
            checked += 1;
        }
    }
    assert!(checked > 1_000, "{checked}");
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
    let r = card([400.0, 800.0], true);
    assert_eq!(r.export([400.49, 800.0], [400.0, 800.0]), r);
    assert_ne!(r.export([400.5, 800.0], [400.0, 800.0]), r);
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
