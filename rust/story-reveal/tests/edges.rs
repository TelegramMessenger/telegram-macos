use telegram_story_reveal::{
    Decision, Glide, Input, Momentum, OMEGA_COLLAPSE, OMEGA_REVEAL, Phase, SPAN, Spring, StoryReveal,
};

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

#[test]
fn a_long_pull_wraps_the_history_and_counts_equal_times() {
    let mut model = StoryReveal::new(false, false);
    model.handle(event(Phase::Began, 0.25, 0.0), 0.0);
    for step in 1..=240 {
        model.handle(event(Phase::Changed, 0.25, step as f64 / 256.0), 0.0);
        assert_eq!(model.sample_count(), (step + 1).min(41));
    }
    model.handle(event(Phase::Changed, 0.25, 0.9375), 0.0);
    assert_eq!(model.sample_count(), 42);
    model.handle(event(Phase::Ended, 0.0, 0.9375), 0.0);
    assert_eq!(target(&model), Some(1.0));
    assert_eq!(model.sample_count(), 0);
}

#[test]
fn earlier_samples_expire_even_behind_newer_or_unordered_times() {
    let mut model = StoryReveal::new(false, false);
    model.handle(event(Phase::Began, 1.0, 0.0), 0.0);
    let events =
        [(0.16, 2), (0.08, 3), (0.15, 4), (0.12, 5), (0.25, 4), (0.29, 4), (f64::NAN, 5), (0.33, 4), (0.50, 2)];
    for (time, count) in events {
        model.handle(event(Phase::Changed, 1.0, time), 0.0);
        assert_eq!(model.sample_count(), count, "at {time}");
    }
    model.handle(event(Phase::Changed, 3.0, 0.50), 0.0);
    model.handle(event(Phase::Ended, 0.0, 0.50), 0.0);
    assert_eq!(target(&model), Some(1.0));
}

#[test]
fn springs_are_critically_damped_bounded_and_quick() {
    assert_eq!((OMEGA_REVEAL, OMEGA_COLLAPSE), (19.0, 22.0));
    for (from, target, velocity) in
        [(0.3, 1.0, 0.0), (1.0, 0.0, 0.0), (0.6, 1.0, 8.0), (0.4, 0.0, -10.0), (0.45, 1.0, -3.0)]
    {
        let omega = if target > from { OMEGA_REVEAL } else { OMEGA_COLLAPSE };
        let spring = Spring { omega, target, from, velocity, start: 100.0 };
        let direction = if target >= from { 1.0 } else { -1.0 };
        let (mut previous, mut settled) = (from, None);
        for step in 1..=360 {
            let time = 100.0 + f64::from(step) / 240.0;
            let value = spring.value(time);
            assert!((value - target) * direction * SPAN < 0.5);
            if velocity * direction >= 0.0 && (value - target).abs() > 0.01 {
                assert!((value - previous) * direction >= -1e-9);
            }
            previous = value;
            if settled.is_none() && spring.is_settled(time) {
                settled = Some(time - 100.0);
            }
        }
        assert!(settled.is_some_and(|seconds| seconds < 0.55));
    }
}

#[test]
fn a_glide_ends_where_its_speed_is_spent() {
    let glide = Glide { start: 0.0, from_fraction: 1.0, from_offset: 0.0, speed: 1000.0 };
    let end = glide.duration();
    let time_constant = end / (1000.0_f64 / 15.0).ln();
    assert!((time_constant - 0.4995).abs() < 0.001);
    assert!((glide.distance(end) - 1000.0 * time_constant * (1.0 - 15.0 / 1000.0)).abs() < 0.01);
    assert!((glide.table_offset(end) - (glide.distance(end) - SPAN)).abs() < 0.01);
    assert!(glide.is_finished(end));
}
