#[allow(dead_code)]
#[path = "../examples/reveal_diff.rs"]
mod harness;

use telegram_story_reveal::{Decision, Input, Momentum, Phase, Presentation, StoryReveal};

#[test]
fn recorded_swift_answers() {
    let recorded = include_str!("swift.txt");
    assert!(recorded.lines().count() > 20);
    for line in recorded.lines() {
        let (events, answer) = line.split_once('|').unwrap();
        assert_eq!(harness::replay(events), answer, "{events}");
    }
}

#[test]
fn a_pull_past_half_opens_the_row() {
    let mut model = StoryReveal::new(false, false);
    let mut input =
        Input { phase: Phase::Began, momentum: Momentum::None, delta_x: 0.0, delta_y: 50.0, precise: true, time: 0.0 };
    assert_eq!(model.handle(input, 0.0), Decision::Consumed);
    input.phase = Phase::Ended;
    input.delta_y = 0.0;
    input.time = 1.0;
    assert_eq!(model.handle(input, 0.0), Decision::Consumed);
    for frame in 0..600 {
        model.advance(1.0 + f64::from(frame) / 120.0);
    }
    assert_eq!(model.presentation(), Presentation::Revealed);
}
