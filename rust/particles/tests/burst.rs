use telegram_particles::{Burst, Effect};

const SIZE: [f64; 2] = [720.0, 480.0];
const FRAME: f64 = 1.0 / 60.0;

#[test]
fn seeded_bursts_replay_until_they_are_over() {
    for (effect, count) in [(Effect::Confetti, 150), (Effect::Strike, 7)] {
        let [mut first, mut second] = [(); 2].map(|()| Burst::new(effect, SIZE, false, false, 42));
        assert_eq!(first.pieces().x.len(), count);
        assert_eq!(first.pieces(), second.pieces());
        let is_over = (0..600).any(|_| {
            let is_over = first.advance(FRAME, false);
            assert_eq!(second.advance(FRAME, false), is_over);
            let pieces = first.pieces();
            assert_eq!(pieces, second.pieces());
            assert!(pieces.x.iter().chain(pieces.y).all(|place| place.is_finite()));
            assert!(pieces.opacity.iter().all(|opacity| (0.0..=1.0).contains(opacity)));
            is_over
        });
        assert!(is_over);
    }
}

#[test]
fn only_a_strike_with_pieces_has_a_first_step() {
    for reduce_motion in [true, false] {
        assert_eq!(Burst::new(Effect::Strike, [0.0; 2], false, reduce_motion, 42).first_step(), None);
    }
    assert_eq!(Burst::new(Effect::Confetti, SIZE, false, false, 42).first_step(), None);
}

#[test]
fn a_reduced_strike_lasts_as_long_without_pieces() {
    for rate in [30, 60, 120, 144] {
        for reduced_from in [0, 10] {
            let mut visible = Burst::new(Effect::Strike, SIZE, false, false, 42);
            let mut quiet = Burst::new(Effect::Strike, SIZE, false, reduced_from == 0, 42);
            assert_eq!([visible.first_step(), quiet.first_step()], [Some(FRAME); 2]);
            assert!(!visible.advance(FRAME, false));
            assert!(!quiet.advance(FRAME, reduced_from == 0));
            let is_over = (0..rate * 12).any(|frame| {
                let is_over = visible.advance(1.0 / f64::from(rate), false);
                assert_eq!(quiet.advance(1.0 / f64::from(rate), frame >= reduced_from), is_over);
                assert!(frame < reduced_from || quiet.pieces().x.is_empty());
                assert!(frame > 0 || !is_over);
                is_over
            });
            assert!(is_over);
            assert!(visible.pieces().y.iter().all(|y| *y >= SIZE[1]));
        }
    }
}

#[test]
fn confetti_starts_outside_and_stops_for_reduced_motion() {
    let start = Burst::new(Effect::Confetti, SIZE, false, false, 17);
    let pieces = start.pieces();
    assert!(pieces.y[..70].iter().all(|y| *y < 0.0));
    assert!(pieces.x[70..110].iter().all(|x| *x < 0.0));
    assert!(pieces.velocity_x[70..110].iter().all(|velocity| *velocity > 0.0));
    assert!(pieces.x[110..].iter().all(|x| *x > SIZE[0]));
    assert!(pieces.velocity_x[110..].iter().all(|velocity| *velocity < 0.0));
    let mut burst = start.clone();
    assert!(!burst.advance(0.0, false));
    assert!(burst.advance(0.1, true));
    assert_eq!(burst.pieces(), pieces);
    assert!(Burst::new(Effect::Strike, SIZE, false, true, 0).pieces().x.is_empty());
    assert!(Burst::new(Effect::Confetti, [0.0; 2], false, false, 0).pieces().x.is_empty());
}

#[test]
fn only_sides_from_1_to_65536_have_pieces() {
    for (side, has_pieces) in [(0.999, false), (1.0, true), (65_536.0, true), (65_536.001, false), (f64::NAN, false)] {
        for size in [[side, 480.0], [720.0, side]] {
            for effect in [Effect::Confetti, Effect::Strike] {
                assert_eq!(!Burst::new(effect, size, false, false, 42).pieces().x.is_empty(), has_pieces, "{size:?}");
            }
        }
    }
}

#[test]
fn a_strike_grows_to_its_size_within_a_tenth_of_a_second() {
    let scale = |steps: &[f64]| {
        let mut burst = Burst::new(Effect::Strike, SIZE, false, false, 42);
        for duration in steps.iter().chain(&[FRAME]) {
            burst.advance(*duration, false);
        }
        burst.pieces().scale[0]
    };
    assert!((scale(&[]) - 0.1).abs() < 1e-6);
    assert!(scale(&[0.02]) < 0.1 + 0.9 * 0.2);
    assert!((scale(&[0.05]) - 0.55).abs() < 1e-4);
    assert_eq!(scale(&[0.1]), 1.0);
    assert_eq!(scale(&[0.1; 5]), 1.0);
}

#[test]
fn single_pieces_lie_where_swift_has_them() {
    let expected = [
        (Effect::Confetti, 90, 0, [158.07995838636998, 78.37192463874817, 1.2414305, 1.0]),
        (Effect::Confetti, 90, 70, [1051.41699552536, -69.8138075992465, 1.7078447, 1.0]),
        (Effect::Confetti, 90, 149, [-145.33107733726501, 64.91317336633801, 5.373737, 1.0]),
        (Effect::Strike, 1, 6, [417.65877741818537, 309.16617587915994, 0.0, 0.1]),
        (Effect::Strike, 45, 6, [414.78477662486245, 300.41997616514004, 0.0, 0.6223751489678747]),
        (Effect::Strike, 90, 3, [324.4041466264671, 288.0594093274109, 0.0, 0.6996286917036819]),
    ];
    for (effect, steps, index, values) in expected {
        let mut burst = Burst::new(effect, SIZE, false, false, 42);
        for _ in 0..steps {
            burst.advance(FRAME, false);
        }
        let pieces = burst.pieces();
        let actual = [pieces.x[index], pieces.y[index], pieces.rotation[index].into(), pieces.scale[index]];
        assert!(actual.iter().zip(values).all(|(a, b)| (a - b).abs() < 0.001), "{effect:?} {steps} {index} {actual:?}");
    }
}
