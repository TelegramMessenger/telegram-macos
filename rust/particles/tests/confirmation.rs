use telegram_particles::{Confirmation, Input, SPRITES, STATES};

const COLUMNS: usize = 122;
const RETURNING: usize = 7680;
const HELD: Input =
    Input { size: [300.0, 40.0], progress: 0.5, steps: 1, delta: 1.0 / 60.0, reduced_motion: false, emitting: true };

fn seen(sprites: &[[f32; 8]]) -> usize {
    sprites.iter().filter(|sprite| sprite[3] > 0.0).count()
}

#[test]
fn frames_stay_in_bounds_and_the_ring_goes_round() {
    assert_eq!((STATES, SPRITES), (242, 11_520));
    let edges = [
        Input { size: [0.0; 2], progress: 0.0, ..HELD },
        Input { size: [1.0; 2], progress: 1.0, ..HELD },
        Input { size: [46.0, 40.0], steps: 3, ..HELD },
        Input { size: [10_000.0, 40.0], progress: 0.999, steps: 100, ..HELD },
    ];
    let mut held = Confirmation::new();
    for input in edges.iter().chain(&[HELD; 500]) {
        held.advance(input);
        assert_eq!((held.states().len(), held.sprites().len()), (STATES, SPRITES));
        assert_eq!(held.states()[0][2], input.progress as f32);
        assert_eq!(held.states()[121], [0.0, -100.0, 0.0, 0.0]);
        assert!(held.sprites().iter().all(|sprite| (0.0..=1.0).contains(&sprite[3])));
    }
    assert!(held.states()[1..=120].iter().all(|state| state[3] == 1.0));
}

#[test]
fn columns_return_after_a_reversal_and_a_resize() {
    let steps = [
        (300.0, 0.8, 0.01, false, 226.2, 0.01, 1.0, 0..0),
        (300.0, 0.2, 0.01, false, 73.8, 0.01, 1.0, 152..212),
        (300.0, 0.5, 0.01, false, 150.0, 0.01, 1.0, 0..0),
        (100.0, 0.5, 0.01, false, 50.0, 0.01, 1.0, 182..242),
        (300.0, 0.6, 10.0, true, 175.4, 0.05, 0.0, 0..0),
        (300.0, 0.0, 0.01, false, 0.0, 0.01, 0.0, 122..192),
    ];
    let (mut held, mut time, mut frames) = (Confirmation::new(), 0.0, Vec::new());
    for (index, (width, progress, delta, reduced_motion, edge, elapsed, emits, returned)) in
        steps.into_iter().enumerate()
    {
        held.advance(&Input { size: [width, 40.0], progress, delta, reduced_motion, ..HELD });
        time += elapsed;
        let states = held.states();
        assert_eq!(states[0], [edge, time, progress as f32, f32::from(u8::from(reduced_motion))]);
        assert_eq!(states[1 + index], [edge, time, progress as f32, emits]);
        let new: Vec<usize> = (COLUMNS..STATES).filter(|column| states[*column] == [time, 1.0, 0.0, 0.0]).collect();
        assert_eq!(new, returned.collect::<Vec<_>>());
        assert!(held.sprites().as_flattened().iter().all(|value| value.is_finite()));
        assert!(held.sprites().iter().all(|sprite| (0.0..=1.0).contains(&sprite[3])));
        frames.push(held.clone());
    }
    let sprites: Vec<_> = frames.iter().map(|frame| frame.sprites().split_at(RETURNING)).collect();
    assert!(seen(sprites[0].0) > 0);
    assert_eq!(seen(sprites[0].1), 0);
    let columns = sprites[1].1.chunks(32).enumerate().filter(|(_, column)| seen(column) > 0);
    assert_eq!(columns.map(|(column, _)| column).collect::<Vec<_>>(), (30..90).collect::<Vec<_>>());
    assert!(frames[2].sprites().iter().zip(frames[3].sprites()).any(|(before, after)| before[0] != after[0]));
    assert!(seen(sprites[3].1) > 0);
    assert_eq!(seen(frames[4].sprites()), 0);
    assert!((frames[4].states()[0][1] - frames[3].states()[0][1] - 0.05).abs() < 1e-5);
    assert_eq!([frames[5].states()[0][0], frames[5].states()[0][2], frames[5].states()[6][3]], [0.0; 3]);
    assert!(seen(sprites[5].1) > 0);
}

#[test]
fn an_edge_that_is_not_a_number_returns_no_column() {
    let mut held = Confirmation::new();
    for progress in [0.8, f64::INFINITY] {
        held.advance(&Input { size: [46.0, 40.0], progress, ..HELD });
    }
    assert!(held.states()[0][0].is_nan());
    assert!(held.states()[COLUMNS..].iter().all(|state| state[1] <= 0.0));
}

#[test]
fn a_new_puff_leaves_nothing_of_the_old_one() {
    let mut held = Confirmation::new();
    for index in 0..121 {
        held.advance(&Input { progress: if index < 120 { 0.9 } else { 0.1 }, delta: 1.0 / 240.0, ..HELD });
    }
    assert_eq!([seen(&held.sprites()[..28]), seen(&held.sprites()[28..64])], [28, 0]);
    assert!(seen(&held.sprites()[64 + 28..128]) > 0);
}

#[test]
fn a_time_that_is_not_a_number_hides_every_grain() {
    for delta in [f64::NEG_INFINITY, f64::NAN] {
        let mut held = Confirmation::new();
        held.advance(&HELD);
        assert!(seen(held.sprites()) > 0);
        held.advance(&Input { delta, ..HELD });
        assert_eq!(seen(held.sprites()), 0);
    }
}

#[test]
fn returning_grains_wait_for_their_delay_and_then_go() {
    for (height, later, is_seen) in [(40.0, 0.36, true), (40.0, 0.37, false), (f64::INFINITY, 0.5, true)] {
        let mut held = Confirmation::new();
        for (progress, delta) in [(0.9, 0.01), (0.1, 0.01), (0.1, later / 10.0)] {
            let steps = if delta < 0.02 { 1 } else { 10 };
            held.advance(&Input { size: [300.0, height], progress, steps, delta, ..HELD });
        }
        assert_eq!(seen(&held.sprites()[RETURNING..]) > 0, is_seen, "{height} {later}");
    }
}

#[test]
fn repeated_inputs_give_the_same_frames() {
    let mut pair = [Confirmation::new(), Confirmation::new()];
    for progress in [0.45, 0.5, 0.6, 0.3, 0.0] {
        for held in &mut pair {
            held.advance(&Input { size: [330.0, 46.0], progress, ..HELD });
        }
        assert_eq!(pair[0].states(), pair[1].states());
        assert_eq!(pair[0].sprites(), pair[1].sprites());
        assert!(seen(pair[0].sprites()) > 0);
    }
}

#[test]
fn single_grains_lie_where_swift_has_them() {
    let mut held = Confirmation::new();
    for index in 0..72 {
        let progress =
            if index < 60 { f64::from(index) / 120.0 } else { (0.5 - f64::from(index - 59) / 30.0).max(0.0) };
        held.advance(&Input { size: [330.0, 46.0], progress, ..HELD });
    }
    let expected = [
        (2247, [114.94637, 66.09383, 0.54142296, 0.58075535, 0.7878906]),
        (2899, [128.19333, 20.788687, 0.31450075, 0.6340192, 0.6498047]),
        (3787, [164.98114, 32.073578, 0.5397778, 0.95553935, 0.790625]),
        (4428, [69.57612, 19.849651, 0.45854557, 0.9880346, 0.8671875]),
        (8289, [54.67578, 53.17578, 0.48140433, 0.9864785, 0.74140626]),
        (8530, [61.30961, 27.73368, 0.17701197, 0.9829806, 0.57187504]),
        (8809, [100.12271, 62.389477, 0.5743703, 0.96631896, 0.8083985]),
        (8934, [107.6889, 41.16324, 0.29850435, 0.83449495, 0.67022705]),
    ];
    for (place, values) in expected {
        let sprite = held.sprites()[place];
        let is_near = |(a, b): (&f32, f32)| (a - b).abs() <= 4.0 * f32::EPSILON * b.abs().max(1.0);
        assert!(sprite.iter().zip(values).all(is_near), "{place} {sprite:?}");
    }
}
