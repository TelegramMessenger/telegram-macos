use telegram_morph_plan::{Plan, Spring, State};

fn floats<const N: usize>(bytes: &[u8]) -> Option<[f64; N]> {
    let (chunks, []) = bytes.as_chunks::<8>() else {
        return None;
    };
    let array: &[[u8; 8]; N] = chunks.try_into().ok()?;
    Some(array.map(f64::from_ne_bytes))
}

fn write_floats(output: &mut [u8], values: &[f64]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() != values.len() {
        return false;
    }
    for (slot, &value) in chunks.iter_mut().zip(values) {
        *slot = value.to_ne_bytes();
    }
    true
}

fn larger(first: f64, second: f64) -> f64 {
    if second >= first { second } else { first }
}

pub fn run(op: u64, input: &[u8], output: &mut [u8]) -> bool {
    match op {
        0 => {
            let Some([omega, damping, t, x0, v0]) = floats::<5>(input) else {
                return false;
            };
            let (x, v) = Spring { omega, damping }.solve(t, x0, v0);
            write_floats(output, &[x, v])
        }
        1 => {
            let Some([omega, damping, x0, v0, tolerance]) = floats::<5>(input) else {
                return false;
            };
            let time = Spring { omega, damping }.settling_time(x0, v0, tolerance);
            write_floats(output, &[time])
        }
        2 | 3 => {
            let Some(v) = floats::<20>(input) else {
                return false;
            };
            let from = State::from_values([v[0], v[1], v[2], v[3], v[4], v[5]]);
            let to = State::from_values([v[6], v[7], v[8], v[9], v[10], v[11]]);
            let velocity = State::from_values([v[12], v[13], v[14], v[15], v[16], v[17]]);
            let plan = Plan::new(from, to, velocity, op == 2);
            write_floats(output, &[plan.duration])
        }
        4 => {
            let Some(v) = floats::<20>(input) else {
                return false;
            };
            let (duration, t) = (v[18], v[19]);
            if t.is_nan() || t <= 0.0 {
                return write_floats(output, &v[0..6]);
            }
            if t >= duration {
                return write_floats(output, &v[6..12]);
            }
            let out = [
                v[6] + Spring::POSITION.solve(t, v[0] - v[6], v[12]).0,
                v[7] + Spring::POSITION.solve(t, v[1] - v[7], v[13]).0,
                larger(1.0, v[8] + Spring::WIDTH.solve(t, v[2] - v[8], v[14]).0),
                larger(1.0, v[9] + Spring::HEIGHT.solve(t, v[3] - v[9], v[15]).0),
                v[10] + Spring::ROUNDNESS.solve(t, v[4] - v[10], v[16]).0,
                v[11] + Spring::OPENNESS.solve(t, v[5] - v[11], v[17]).0,
            ];
            write_floats(output, &out)
        }
        5 => {
            let Some(v) = floats::<20>(input) else {
                return false;
            };
            let (duration, t) = (v[18], v[19]);
            if t.is_nan() || t <= 0.0 {
                return write_floats(output, &v[0..6]);
            }
            if t >= duration {
                return write_floats(output, &v[6..12]);
            }
            let out = [
                v[6] + Spring::COLLAPSE.solve(t, v[0] - v[6], v[12]).0,
                v[7] + Spring::COLLAPSE.solve(t, v[1] - v[7], v[13]).0,
                larger(1.0, v[8] + Spring::COLLAPSE.solve(t, v[2] - v[8], v[14]).0),
                larger(1.0, v[9] + Spring::COLLAPSE.solve(t, v[3] - v[9], v[15]).0),
                v[10] + Spring::COLLAPSE.solve(t, v[4] - v[10], v[16]).0,
                v[11] + Spring::COLLAPSE.solve(t, v[5] - v[11], v[17]).0,
            ];
            write_floats(output, &out)
        }
        6 => {
            let Some(v) = floats::<20>(input) else {
                return false;
            };
            let (duration, t) = (v[18], v[19]);
            if !(t < duration) {
                return write_floats(output, &[0.0; 6]);
            }
            let out = [
                Spring::POSITION.solve(t, v[0] - v[6], v[12]).1,
                Spring::POSITION.solve(t, v[1] - v[7], v[13]).1,
                Spring::WIDTH.solve(t, v[2] - v[8], v[14]).1,
                Spring::HEIGHT.solve(t, v[3] - v[9], v[15]).1,
                Spring::ROUNDNESS.solve(t, v[4] - v[10], v[16]).1,
                Spring::OPENNESS.solve(t, v[5] - v[11], v[17]).1,
            ];
            write_floats(output, &out)
        }
        7 => {
            let Some(v) = floats::<20>(input) else {
                return false;
            };
            let (duration, t) = (v[18], v[19]);
            if !(t < duration) {
                return write_floats(output, &[0.0; 6]);
            }
            let out = [
                Spring::COLLAPSE.solve(t, v[0] - v[6], v[12]).1,
                Spring::COLLAPSE.solve(t, v[1] - v[7], v[13]).1,
                Spring::COLLAPSE.solve(t, v[2] - v[8], v[14]).1,
                Spring::COLLAPSE.solve(t, v[3] - v[9], v[15]).1,
                Spring::COLLAPSE.solve(t, v[4] - v[10], v[16]).1,
                Spring::COLLAPSE.solve(t, v[5] - v[11], v[17]).1,
            ];
            write_floats(output, &out)
        }
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_morph_plan::Rect;

    fn pack(values: &[f64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_ne_bytes()).collect()
    }

    fn unpack<const N: usize>(bytes: &[u8]) -> [f64; N] {
        floats::<N>(bytes).unwrap()
    }

    #[test]
    fn border_matches_plan_and_spring_bit_for_bit() {
        let avatar = State::from_rect(Rect { x: 32.0, y: 410.0, width: 50.0, height: 50.0 }, 25.0, 0.0);
        let story = State::from_rect(Rect { x: 397.5, y: 20.0, width: 405.0, height: 720.0 }, 10.0, 1.0);
        let open = Plan::new(avatar, story, State::default(), true);
        let cut = open.duration * 0.2;
        let cases = [
            (avatar, story, State::default(), true),
            (story, avatar, State::default(), false),
            (open.state(cut), avatar, open.velocity(cut), false),
            (
                State::from_values([0.0, 0.0, -5.0, 0.0, 3.0, 0.0]),
                State::from_values([10.0, 10.0, 0.2, 0.2, 0.0, 1.0]),
                State::from_values([0.0, 0.0, -400.0, -400.0, 0.0, 0.0]),
                true,
            ),
        ];
        for (from, to, vel, expanding) in cases {
            let plan = Plan::new(from, to, vel, expanding);
            let mut input = [0.0; 20];
            input[0..6].copy_from_slice(&from.values());
            input[6..12].copy_from_slice(&to.values());
            input[12..18].copy_from_slice(&vel.values());
            let mut dur_out = [0u8; 8];
            assert!(run(if expanding { 2 } else { 3 }, &pack(&input), &mut dur_out));
            let duration = unpack::<1>(&dur_out)[0];
            assert_eq!(duration.to_bits(), plan.duration.to_bits());
            input[18] = duration;
            for t in [-0.1, 0.0, duration * 0.05, duration * 0.5, duration * 0.99, duration, duration + 0.1, f64::NAN] {
                input[19] = t;
                let bytes = pack(&input);
                let mut state_out = [0u8; 48];
                let mut vel_out = [0u8; 48];
                assert!(run(if expanding { 4 } else { 5 }, &bytes, &mut state_out));
                assert!(run(if expanding { 6 } else { 7 }, &bytes, &mut vel_out));
                let got_state = unpack::<6>(&state_out);
                let exp_state = plan.state(t).values();
                let got_vel = unpack::<6>(&vel_out);
                let exp_vel = plan.velocity(t).values();
                for i in 0..6 {
                    assert_eq!(got_state[i].to_bits(), exp_state[i].to_bits());
                    assert_eq!(got_vel[i].to_bits(), exp_vel[i].to_bits());
                }
            }
        }
        for spring in [Spring::WIDTH, Spring::COLLAPSE, Spring { omega: 10.0, damping: 1.6 }] {
            let mut out2 = [0u8; 16];
            assert!(run(0, &pack(&[spring.omega, spring.damping, 0.13, -37.5, 800.0]), &mut out2));
            let (x, v) = spring.solve(0.13, -37.5, 800.0);
            let got = unpack::<2>(&out2);
            assert_eq!((got[0].to_bits(), got[1].to_bits()), (x.to_bits(), v.to_bits()));

            let mut out1 = [0u8; 8];
            assert!(run(1, &pack(&[spring.omega, spring.damping, 600.0, -120.0, 0.2]), &mut out1));
            assert_eq!(unpack::<1>(&out1)[0].to_bits(), spring.settling_time(600.0, -120.0, 0.2).to_bits());
        }
    }

    #[test]
    fn refuses_bad_ops_and_lengths() {
        let mut out48 = [0u8; 48];
        let mut out16 = [0u8; 16];
        let mut out8 = [0u8; 8];
        assert!(!run(8, &[0u8; 160], &mut out48));
        assert!(!run(0, &[0u8; 32], &mut out16));
        assert!(!run(0, &[0u8; 40], &mut out8));
        assert!(!run(1, &[0u8; 32], &mut out8));
        assert!(!run(1, &[0u8; 40], &mut out16));
        assert!(!run(2, &[0u8; 144], &mut out8));
        assert!(!run(2, &[0u8; 160], &mut out16));
        assert!(!run(4, &[0u8; 152], &mut out48));
        assert!(!run(4, &[0u8; 160], &mut out8));
        assert!(!run(6, &[0u8; 160], &mut out16));
        assert!(!run(7, &[0u8; 159], &mut out48));
    }
}
