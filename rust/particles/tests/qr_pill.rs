use telegram_particles::qr_pill::{State, outline, shatter, timer, wire};

fn compare(a: &[f64], b: &[f64]) {
    assert_eq!(a.len(), b.len());
    for (a, b) in a.iter().zip(b) {
        assert!(
            (a - b).abs() <= 1e-10 * a.abs().max(b.abs()).max(1.),
            "{a} != {b}"
        );
    }
}
fn digest(p: &[[f64; 6]]) -> [f64; 7] {
    let mut values = [0.; 7];
    values[0] = p.len() as f64;
    for row in p {
        for i in 0..6 {
            values[i + 1] += row[i];
        }
    }
    values
}
#[test]
fn recorded_swift_frames() {
    for line in include_str!("qr_pill_swift.txt").lines() {
        let mut words = line.split_whitespace();
        let kind = words.next().unwrap();
        let v: Vec<f64> = words.map(|s| s.parse().unwrap()).collect();
        match kind {
            "T" => compare(
                &digest(&timer(
                    State {
                        issued: 0.,
                        pour_from: v[3],
                        lifetime: 60.,
                    },
                    v[0],
                    v[1],
                    v[2],
                )),
                &v[4..],
            ),
            "S" => compare(&digest(&shatter(0., v[0], v[1], v[2])), &v[3..]),
            "O" => {
                let p = outline(v[0], 0., 0., v[1], v[2], v[3], v[4]);
                compare(
                    &[
                        p.len() as f64,
                        p.iter().map(|x| x[0]).sum(),
                        p.iter().map(|x| x[1]).sum(),
                    ],
                    &v[5..],
                );
            }
            _ => panic!(),
        }
    }
}
#[test]
fn bounded_wire_and_cache_changes() {
    let mut out = [0u8; 8];
    assert!(!wire(0, &[0; 49], &mut out));
    assert!(!wire(3, &[0; 48], &mut out));
    let invalid = [f64::NAN, 0., 60., 100., 24., 1.]
        .into_iter()
        .flat_map(f64::to_le_bytes)
        .collect::<Vec<_>>();
    assert!(!wire(0, &invalid, &mut out));
    let s = State {
        issued: 0.,
        pour_from: 0.,
        lifetime: 60.,
    };
    let a = timer(s, 100., 24., 0.4);
    let _ = timer(s, 210., 24., 0.4);
    assert_eq!(a, timer(s, 100., 24., 0.4));
    let a = shatter(0., 100., 0.6, 0.2);
    let _ = shatter(0., 200., 0.8, 0.1);
    assert_eq!(a, shatter(0., 100., 0.6, 0.2));
}
