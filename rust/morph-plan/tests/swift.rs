#[path = "../examples/compare.rs"]
mod compare;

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
fn answers_as_swift_recorded_them() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once('\t').expect("a case and its answer");
        let answers: Vec<f64> = compare::answer(case).split_whitespace().map(word).collect();
        let recorded: Vec<f64> = expected.split_whitespace().map(word).collect();
        assert_eq!(answers.len(), recorded.len(), "{case}");
        for (position, (answer, recorded)) in answers.iter().zip(&recorded).enumerate() {
            assert!(equal(*answer, *recorded), "{case} #{position}: {:016x} and {:016x}", answer.to_bits(), recorded.to_bits());
        }
        count += 1;
    }
    assert_eq!(count, 200);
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
