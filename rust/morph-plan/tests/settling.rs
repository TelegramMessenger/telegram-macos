use telegram_morph_plan::{MAXIMUM_DURATION, STEP, Spring};

fn full_scan(spring: Spring, displacement: f64, velocity: f64, tolerance: f64) -> f64 {
    if displacement == 0.0 && velocity == 0.0 {
        return 0.0;
    }
    let step = STEP / 4.0;
    let (mut last, mut time) = (0.0, 0.0);
    while time <= MAXIMUM_DURATION {
        if spring.solve(time, displacement, velocity).0.abs() > tolerance {
            last = time;
        }
        time += step;
    }
    if last == 0.0 && displacement.abs() <= tolerance { 0.0 } else { (last + step).min(MAXIMUM_DURATION) }
}

fn compare(spring: Spring, x: f64, v: f64, tolerance: f64) {
    assert_eq!(
        spring.settling_time(x, v, tolerance).to_bits(),
        full_scan(spring, x, v, tolerance).to_bits(),
        "{spring:?} displacement {x} velocity {v} tolerance {tolerance}"
    );
}

#[test]
fn the_last_crossing_uses_the_same_accumulated_time_and_strict_threshold() {
    for spring in
        [Spring::POSITION, Spring::WIDTH, Spring::HEIGHT, Spring::ROUNDNESS, Spring::OPENNESS, Spring::COLLAPSE]
    {
        let mut time = 0.0;
        for i in 0..960 {
            if matches!(i, 0 | 1 | 57 | 167 | 393 | 959) {
                let tolerance = spring.solve(time, 0.0, 100.0).0.abs();
                for limit in [tolerance.next_down(), tolerance, tolerance.next_up()] {
                    compare(spring, 0.0, 100.0, limit);
                }
            }
            time += STEP / 4.0;
        }
    }
}

#[test]
fn unusual_inputs_match_the_full_scan() {
    for spring in [
        Spring::HEIGHT,
        Spring::COLLAPSE,
        Spring { omega: 2.0, damping: 1.5 },
        Spring { omega: -3.0, damping: 0.7 },
        Spring { omega: 8.0, damping: 0.0 },
    ] {
        for (x, v, limit) in [
            (0.0, 0.0, -1.0),
            (0.2, 0.0, 0.2),
            (f64::MAX, f64::MAX, 1.0),
            (f64::NAN, 1.0, 0.2),
            (1.0, 0.0, f64::NAN),
            (1.0, f64::INFINITY, f64::INFINITY),
            (1.0, -3.0, f64::from_bits(1)),
        ] {
            compare(spring, x, v, limit);
        }
    }
}
