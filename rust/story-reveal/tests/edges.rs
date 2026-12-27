use telegram_story_reveal::{Decision, Input, Momentum, Phase, StoryReveal};

fn event(phase: Phase, delta_y: f64, time: f64) -> Input {
    Input { phase, momentum: Momentum::None, delta_x: 0.0, delta_y, precise: true, time }
}

fn target(model: &StoryReveal) -> Option<f64> {
    model.spring().map(|spring| spring.target)
}

#[test]
fn a_flick_of_400_points_a_second_opens_a_row_below_half() {
    let mut model = StoryReveal::new(false, false);
    model.handle(event(Phase::Began, 10.0, 0.0), 0.0);
    model.handle(event(Phase::Changed, 10.0, 0.02), 0.0);
    model.handle(event(Phase::Ended, 0.0, 0.05), 0.0);
    assert_eq!(target(&model), Some(1.0));
}

#[test]
fn momentum_after_a_drag_that_closes_stays_with_the_row() {
    let mut model = StoryReveal::new(false, false);
    model.handle(event(Phase::Began, 20.0, 0.0), 0.0);
    model.handle(event(Phase::Ended, 0.0, 1.0), 0.0);
    assert_eq!(target(&model), Some(0.0));
    let momentum = Input { momentum: Momentum::Began, ..event(Phase::None, -5.0, 1.01) };
    assert_eq!(model.handle(momentum, 0.0), Decision::Consumed);
}

#[test]
fn the_list_has_scrolled_away_beyond_four_points() {
    let mut model = StoryReveal::new(true, false);
    model.table_did_scroll(4.0, 1.0);
    assert_eq!(target(&model), None);
    model.table_did_scroll(4.1, 1.0);
    assert_eq!(target(&model), Some(0.0));
}

#[test]
fn samples_are_kept_for_two_velocity_windows() {
    let mut model = StoryReveal::new(false, false);
    model.handle(event(Phase::Began, 1.0, 0.0), 0.0);
    model.handle(event(Phase::Changed, 1.0, 0.1), 0.0);
    assert_eq!(model.sample_count(), 2);
    model.handle(event(Phase::Changed, 1.0, 0.2), 0.0);
    assert_eq!(model.sample_count(), 2);
}

#[test]
fn a_row_left_past_half_opens_when_the_model_is_disabled() {
    let mut model = StoryReveal::new(false, false);
    model.handle(event(Phase::Began, 45.0, 0.0), 0.0);
    model.set_enabled(false);
    assert_eq!(target(&model), Some(1.0));
}

#[test]
fn a_long_pull_stops_at_the_whole_row() {
    let mut model = StoryReveal::new(false, false);
    model.handle(event(Phase::Began, 200.0, 0.0), 0.0);
    assert_eq!(model.fraction(), 1.0);
}
