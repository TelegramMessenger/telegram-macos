use telegram_story_reveal::{Axis, Decision::{Consumed, PassThrough}, Input, Momentum, Phase, Presentation, SPAN, StoryReveal};

const DT: f64 = 1.0 / 120.0;

struct Clock(f64);
impl Clock {
    fn new() -> Self { Self(100.0) }
    fn input(&mut self, phase: Phase, dy: f64, dx: f64, momentum: Momentum, precise: bool, dt: f64) -> Input {
        self.0 += dt;
        Input { phase, momentum, delta_x: dx, delta_y: dy, precise, time: self.0 }
    }
    fn event(&mut self, model: &mut StoryReveal, phase: Phase, dy: f64, offset: f64) -> telegram_story_reveal::Decision {
        self.send(model, phase, dy, 0.0, Momentum::None, true, DT, offset)
    }
    fn send(&mut self, model: &mut StoryReveal, phase: Phase, dy: f64, dx: f64, momentum: Momentum, precise: bool, dt: f64, offset: f64) -> telegram_story_reveal::Decision {
        model.handle(self.input(phase, dy, dx, momentum, precise, dt), offset)
    }
    fn drag(&mut self, model: &mut StoryReveal, deltas: &[f64], offset: f64, dt: f64, end: bool) -> Vec<telegram_story_reveal::Decision> {
        let mut decisions = Vec::new();
        for (i, &dy) in deltas.iter().enumerate() {
            decisions.push(self.send(model, if i == 0 { Phase::Began } else { Phase::Changed }, dy, 0.0, Momentum::None, true, dt, offset));
        }
        if end { decisions.push(self.send(model, Phase::Ended, 0.0, 0.0, Momentum::None, true, dt, offset)); }
        decisions
    }
    fn settle(&mut self, model: &mut StoryReveal, seconds: f64) -> Vec<f64> {
        let mut values = Vec::new();
        let end = self.0 + seconds;
        while self.0 < end {
            self.0 += DT;
            model.advance(self.0);
            values.push(model.fraction());
        }
        values
    }
    fn glide(&mut self, model: &mut StoryReveal, seconds: f64) -> Vec<(f64, f64)> {
        let mut values = Vec::new();
        let mut offset = 0.0;
        let end = self.0 + seconds;
        while self.0 < end {
            self.0 += DT;
            model.advance(self.0);
            offset += model.take_table_delta().unwrap_or(0.0);
            values.push((model.fraction(), offset));
        }
        values
    }
}
fn model() -> StoryReveal { StoryReveal::new(false, false) }
fn revealed() -> StoryReveal { StoryReveal::new(true, false) }
fn target(model: &StoryReveal) -> Option<f64> { model.spring().map(|spring| spring.target) }
fn near(actual: f64, expected: f64, accuracy: f64) {
    assert!((actual - expected).abs() <= accuracy, "{actual} != {expected} ± {accuracy}");
}

#[test]
fn tracking_hold_snap_flick_and_reopen() {
    let mut c = Clock::new();
    let mut m = model();
    assert_eq!(c.drag(&mut m, &[3., 12., 12., 12., 12., 12.], 0., DT, false), vec![Consumed; 6]);
    near(m.fraction(), 63. / SPAN, 1e-9);
    assert!(m.is_tracking());
    assert!(m.spring().is_none());
    let held = m.fraction();
    for _ in 0..10 { assert_eq!(c.event(&mut m, Phase::Stationary, 0., 0.), Consumed); }
    assert_eq!(m.fraction(), held);
    assert!(m.spring().is_none());
    for (deltas, goal) in [(vec![5.; 8], 1.), (vec![5.; 5], 0.)] {
        let mut m = model();
        c.drag(&mut m, &deltas, 0., 0.05, true);
        assert_eq!(target(&m), Some(goal));
        assert_eq!(c.settle(&mut m, 1.).last(), Some(&goal));
    }
    let mut flick_open = model();
    c.drag(&mut flick_open, &[2., 6., 7.], 0., DT, true);
    assert!(flick_open.fraction() < 0.5);
    assert_eq!(target(&flick_open), Some(1.));
    let mut flick_close = revealed();
    c.drag(&mut flick_close, &[-4., -5., -5.], 0., DT, true);
    assert!(flick_close.fraction() > 0.5);
    assert!(flick_close.glide().is_some());
    assert!(flick_close.spring().is_none());
    let mut collapse = revealed();
    assert_eq!(c.drag(&mut collapse, &[-20.; 6], 0., DT, false), [Consumed, Consumed, Consumed, Consumed, PassThrough, PassThrough]);
    assert_eq!(collapse.fraction(), 0.);
    assert!(!collapse.is_tracking());
    let mut reopen = model();
    c.drag(&mut reopen, &[15.; 3], 0., DT, false);
    assert_eq!(c.event(&mut reopen, Phase::Changed, -30., 0.), Consumed);
    assert_eq!(c.event(&mut reopen, Phase::Changed, -30., 0.), Consumed);
    assert_eq!(reopen.fraction(), 0.);
    assert_eq!(c.event(&mut reopen, Phase::Changed, -5., 0.), PassThrough);
    assert_eq!(c.event(&mut reopen, Phase::Changed, 10., 0.), Consumed);
    near(reopen.fraction(), 10. / SPAN, 1e-9);
    let mut full_pull = model();
    assert_eq!(c.drag(&mut full_pull, &[40.; 4], 0., DT, false), vec![Consumed; 4]);
    assert_eq!(full_pull.fraction(), 1.);
}

#[test]
fn a_pull_that_scrolls_the_list_to_its_top_goes_on_into_the_stories_on_a_phone() {
    let mut c = Clock::new();
    for is_phone in [true, false] {
        let mut m = StoryReveal::new(false, is_phone);
        c.drag(&mut m, &[30.; 2], 40., DT, false);
        assert_eq!(m.fraction(), 0.);
        let decision = if is_phone { Consumed } else { PassThrough };
        for _ in 0..3 { assert_eq!(c.event(&mut m, Phase::Changed, 20., 0.), decision); }
        assert_eq!(c.event(&mut m, Phase::Ended, 0., 0.), decision);
        assert_eq!(c.settle(&mut m, 1.).last(), Some(&(if is_phone { 1. } else { 0. })));
    }
}

#[test]
fn revealed_and_below_top_guards_and_momentum() {
    let mut c = Clock::new();
    let mut r = revealed();
    assert_eq!(c.drag(&mut r, &[10.; 3], 0., DT, false), [PassThrough; 3]);
    assert_eq!(c.event(&mut r, Phase::Ended, 0., -20.), PassThrough);
    assert_eq!(c.event(&mut r, Phase::Began, 0., 0.), PassThrough);
    assert_eq!(c.event(&mut r, Phase::Changed, 10., 0.), PassThrough);
    assert_eq!(c.event(&mut r, Phase::Changed, -30., 0.), Consumed);
    near(r.fraction(), 1. - 30. / SPAN, 1e-9);
    assert_eq!(c.event(&mut r, Phase::Changed, 30., 0.), Consumed);
    near(r.fraction(), 1., 1e-9);
    let mut below = model();
    let mut offset: f64 = 60.;
    assert_eq!(c.event(&mut below, Phase::Began, 10., offset), PassThrough);
    for _ in 0..8 {
        offset = (offset - 10.).max(0.);
        assert_eq!(c.event(&mut below, Phase::Changed, 10., offset), PassThrough);
    }
    assert_eq!(below.fraction(), 0.);
    assert!(below.spring().is_none());
    let mut scrolled_away = model();
    assert_eq!(c.event(&mut scrolled_away, Phase::Began, -10., 0.), PassThrough);
    assert_eq!(c.event(&mut scrolled_away, Phase::Changed, -10., 20.), PassThrough);
    assert_eq!(c.event(&mut scrolled_away, Phase::Changed, 10., 0.), PassThrough);
    assert_eq!(scrolled_away.fraction(), 0.);
    let mut mom_closed = model();
    c.drag(&mut mom_closed, &[-10., 10.], 300., DT, true);
    assert_eq!(c.send(&mut mom_closed, Phase::None, 30., 0., Momentum::Began, true, DT, 0.), PassThrough);
    assert_eq!(c.send(&mut mom_closed, Phase::None, 20., 0., Momentum::Changed, true, DT, 0.), PassThrough);
    assert_eq!(mom_closed.fraction(), 0.);
    let mut mom_open = model();
    c.drag(&mut mom_open, &[20.; 4], 0., DT, true);
    assert_eq!(c.send(&mut mom_open, Phase::None, 15., 0., Momentum::Began, true, DT, 0.), Consumed);
    assert_eq!(c.send(&mut mom_open, Phase::None, 10., 0., Momentum::Changed, true, DT, 0.), Consumed);
    let mut snapping = model();
    c.drag(&mut snapping, &[5.; 8], 0., 0.05, true);
    assert_eq!(c.send(&mut snapping, Phase::None, 4., 0., Momentum::Changed, true, DT, 0.), Consumed);
    assert_eq!(c.send(&mut snapping, Phase::None, -4., 0., Momentum::Changed, true, DT, 0.), Consumed);
}

#[test]
fn glide_deceleration_and_interruption() {
    let mut c = Clock::new();
    let mut m = revealed();
    let decisions = c.drag(&mut m, &[-6., -8., -10.], 0., DT, true);
    assert_eq!(decisions.last(), Some(&Consumed));
    assert!(m.spring().is_none());
    let glide = m.glide().expect("a flick up glides");
    near(glide.from_fraction, 1. - 24. / SPAN, 1e-9);
    assert_eq!(c.send(&mut m, Phase::None, -12., 0., Momentum::Began, true, DT, 0.), Consumed);
    let values = c.glide(&mut m, 3.);
    assert_eq!(values.last().map(|v| v.0), Some(0.));
    near(values.last().map_or(0., |v| v.1), -0.001 / 0.998_f64.ln() * (glide.speed - 15.) - glide.from_fraction * SPAN, 0.01);
    assert!(m.glide().is_none());
    assert_eq!(m.presentation(), Presentation::Concealed);
    let mut travel = vec![24.];
    travel.extend(values.iter().map(|&(fraction, offset)| (1. - fraction) * SPAN + offset));
    let mut last_step = f64::MAX;
    for pair in travel.windows(2) {
        let step = pair[1] - pair[0];
        assert!(step >= -1e-9);
        assert!(step <= last_step + 1e-6);
        last_step = step;
    }
    let mut last_event = revealed();
    assert_eq!(c.drag(&mut last_event, &[-30.; 3], 0., DT, true).last(), Some(&Consumed));
    assert_eq!(last_event.glide().map(|g| g.from_fraction), Some(0.));
    assert!(c.glide(&mut last_event, 3.).last().map_or(0., |v| v.1) > 300.);
    let mut slow_close = revealed();
    c.drag(&mut slow_close, &[-5.; 9], 0., 0.05, true);
    assert!(slow_close.glide().is_none());
    assert_eq!(target(&slow_close), Some(0.));
    assert!(!c.glide(&mut slow_close, 3.).iter().any(|v| v.1 != 0.));
    let mut touch_stop = revealed();
    c.drag(&mut touch_stop, &[-6., -8., -10.], 0., DT, true);
    c.glide(&mut touch_stop, 0.2);
    assert_eq!(c.event(&mut touch_stop, Phase::MayBegin, 0., 50.), PassThrough);
    assert!(touch_stop.glide().is_none());
    assert!(touch_stop.take_table_delta().is_some());
    assert!(touch_stop.take_table_delta().is_none());
    let mut old_touch = revealed();
    c.drag(&mut old_touch, &[-6., -8., -10.], 0., DT, true);
    c.glide(&mut old_touch, 0.3);
    let frac = old_touch.fraction();
    assert_eq!(old_touch.handle(Input { phase: Phase::MayBegin, momentum: Momentum::None, delta_x: 0., delta_y: 0., precise: true, time: c.0 - 0.02 }, 80.), PassThrough);
    assert!(old_touch.glide().is_none());
    assert!(old_touch.take_table_delta().unwrap_or(0.) >= 0.);
    assert!(old_touch.fraction() <= frac);
    let mut wheel_stop = revealed();
    c.drag(&mut wheel_stop, &[-6., -8., -10.], 0., DT, true);
    c.glide(&mut wheel_stop, 0.01);
    c.send(&mut wheel_stop, Phase::None, -1., 0., Momentum::None, false, DT, 0.);
    assert!(wheel_stop.glide().is_none());
    assert_eq!(target(&wheel_stop), Some(0.));
    let mut state_stop = revealed();
    c.drag(&mut state_stop, &[-6., -8., -10.], 0., DT, true);
    state_stop.set_revealed(true, true, c.0);
    assert!(state_stop.glide().is_none());
    assert_eq!(target(&state_stop), Some(1.));
    assert!(state_stop.take_table_delta().is_none());
}

#[test]
fn wheel_axis_lock_and_precise_phaseless_events() {
    let mut c = Clock::new();
    let mut wheel = model();
    assert_eq!(c.send(&mut wheel, Phase::None, 4., 0., Momentum::None, false, DT, 40.), PassThrough);
    assert_eq!(c.send(&mut wheel, Phase::None, 4., 0., Momentum::None, false, DT, 0.), Consumed);
    assert_eq!(c.settle(&mut wheel, 1.).last(), Some(&1.));
    assert_eq!(c.send(&mut wheel, Phase::None, -4., 0., Momentum::None, false, DT, 0.), Consumed);
    assert_eq!(c.send(&mut wheel, Phase::None, -4., 0., Momentum::None, false, DT, 0.), PassThrough);
    assert_eq!(c.settle(&mut wheel, 1.).last(), Some(&0.));
    let mut horiz = model();
    assert_eq!(c.send(&mut horiz, Phase::Began, 1., 8., Momentum::None, true, DT, 0.), PassThrough);
    assert_eq!(horiz.axis(), Axis::Horizontal);
    assert_eq!(c.send(&mut horiz, Phase::Changed, 6., 2., Momentum::None, true, DT, 0.), PassThrough);
    let mut diag = model();
    assert_eq!(c.send(&mut diag, Phase::Began, 6., 4., Momentum::None, true, DT, 0.), Consumed);
    assert_eq!(diag.axis(), Axis::Vertical);
    assert_eq!(c.send(&mut diag, Phase::Changed, 1., 9., Momentum::None, true, DT, 0.), Consumed);
    near(diag.fraction(), 7. / SPAN, 1e-9);
    let mut empty_top = model();
    assert_eq!(c.event(&mut empty_top, Phase::Began, 0., 0.), Consumed);
    assert_eq!(empty_top.axis(), Axis::Undecided);
    assert_eq!(c.event(&mut empty_top, Phase::Changed, 5., 0.), Consumed);
    assert_eq!(empty_top.axis(), Axis::Vertical);
    let mut empty_below = model();
    assert_eq!(c.event(&mut empty_below, Phase::Began, 0., 40.), PassThrough);
    assert_eq!(c.event(&mut empty_below, Phase::Changed, 5., 40.), PassThrough);
    let mut phaseless = model();
    assert_eq!(c.event(&mut phaseless, Phase::None, -3., 0.), PassThrough);
    assert_eq!(c.send(&mut phaseless, Phase::None, 1., 6., Momentum::None, true, DT, 0.), PassThrough);
    assert_eq!(c.event(&mut phaseless, Phase::None, 3., 0.), Consumed);
    assert_eq!(target(&phaseless), Some(1.));
}

#[test]
fn catching_interrupting_disabling_and_presentation() {
    let mut c = Clock::new();
    let mut catch_snap = model();
    c.drag(&mut catch_snap, &[5.; 8], 0., 0.05, true);
    c.0 += 0.06;
    assert_eq!(c.send(&mut catch_snap, Phase::MayBegin, 0., 0., Momentum::None, true, 0., 0.), PassThrough);
    assert!(catch_snap.spring().is_none());
    let caught = catch_snap.fraction();
    assert_eq!(c.event(&mut catch_snap, Phase::Began, -6., 0.), Consumed);
    near(catch_snap.fraction(), caught - 6. / SPAN, 1e-9);
    let mut lift_snap = model();
    c.drag(&mut lift_snap, &[5.; 8], 0., 0.05, true);
    c.0 += 0.06;
    c.send(&mut lift_snap, Phase::MayBegin, 0., 0., Momentum::None, true, 0., 0.);
    assert_eq!(c.event(&mut lift_snap, Phase::Cancelled, 0., 0.), PassThrough);
    assert_eq!(target(&lift_snap), Some(1.));
    assert_eq!(c.settle(&mut lift_snap, 1.).last(), Some(&1.));
    let mut lift_glide = revealed();
    c.drag(&mut lift_glide, &[-6., -8., -10.], 0., DT, true);
    c.glide(&mut lift_glide, 0.01);
    c.send(&mut lift_glide, Phase::MayBegin, 0., 0., Momentum::None, true, 0., 0.);
    c.send(&mut lift_glide, Phase::Cancelled, 0., 0., Momentum::None, true, 0., 0.);
    assert_eq!(target(&lift_glide), Some(0.));
    assert_eq!(c.settle(&mut lift_glide, 1.).last(), Some(&0.));
    let mut sideways = model();
    c.drag(&mut sideways, &[5.; 8], 0., 0.05, true);
    c.0 += 0.06;
    c.send(&mut sideways, Phase::MayBegin, 0., 0., Momentum::None, true, 0., 0.);
    assert_eq!(c.send(&mut sideways, Phase::Began, 1., 9., Momentum::None, true, DT, 0.), PassThrough);
    assert_eq!(target(&sideways), Some(1.));
    let mut stranded = revealed();
    stranded.set_revealed(false, true, c.0);
    c.settle(&mut stranded, 0.03);
    c.send(&mut stranded, Phase::MayBegin, 0., 0., Momentum::None, true, 0., 0.);
    stranded.finish_if_partial(c.0);
    assert_eq!(target(&stranded), Some(0.));
    let mut new_spring = revealed();
    new_spring.set_revealed(false, true, c.0);
    c.settle(&mut new_spring, 0.03);
    c.send(&mut new_spring, Phase::MayBegin, 0., 0., Momentum::None, true, 0., 0.);
    c.send(&mut new_spring, Phase::None, 1., 0., Momentum::None, false, DT, 0.);
    c.settle(&mut new_spring, 0.03);
    c.send(&mut new_spring, Phase::MayBegin, 0., 0., Momentum::None, true, 0., 0.);
    c.send(&mut new_spring, Phase::Cancelled, 0., 0., Momentum::None, true, 0., 0.);
    assert_eq!(target(&new_spring), Some(1.));
    let mut dis_running = revealed();
    dis_running.set_revealed(false, true, c.0);
    c.settle(&mut dis_running, 0.05);
    dis_running.set_enabled(false);
    assert_eq!(c.event(&mut dis_running, Phase::Began, 10., 0.), PassThrough);
    assert_eq!(c.settle(&mut dis_running, 1.).last(), Some(&0.));
    let mut dis_mid = model();
    c.drag(&mut dis_mid, &[10.; 3], 0., DT, false);
    c.0 += 5.;
    dis_mid.advance(c.0);
    dis_mid.set_enabled(false);
    assert!(!dis_mid.is_tracking());
    near(dis_mid.spring().map_or(0., |s| s.start), c.0, 1e-9);
    assert_eq!(c.settle(&mut dis_mid, 1.).last(), Some(&0.));
    assert_eq!(c.send(&mut dis_mid, Phase::None, 4., 0., Momentum::None, false, DT, 0.), PassThrough);
    let mut scroll_away = revealed();
    scroll_away.table_did_scroll(2., c.0);
    assert!(scroll_away.spring().is_none());
    scroll_away.table_did_scroll(40., c.0);
    assert_eq!(target(&scroll_away), Some(0.));
    c.send(&mut scroll_away, Phase::MayBegin, 0., 0., Momentum::None, true, DT, 40.);
    assert_eq!(target(&scroll_away), Some(0.));
    assert_eq!(c.settle(&mut scroll_away, 1.).last(), Some(&0.));
    let mut pres = model();
    assert_eq!(pres.presentation(), Presentation::Concealed);
    c.drag(&mut pres, &[15.; 2], 0., DT, false);
    assert_eq!(pres.presentation(), Presentation::Moving { fraction: 30. / SPAN, opening: false, tracking: true });
    c.event(&mut pres, Phase::Changed, 60., 0.);
    assert_eq!(pres.presentation(), Presentation::Moving { fraction: 1., opening: true, tracking: true });
    c.event(&mut pres, Phase::Ended, 0., 0.);
    assert_eq!(pres.presentation(), Presentation::Revealed);
    c.drag(&mut pres, &[-6., -8., -10.], 0., DT, true);
    c.glide(&mut pres, 0.3);
    assert!(pres.glide().is_some());
    assert_eq!(pres.presentation(), Presentation::Concealed);
    pres.set_revealed(true, true, c.0);
    assert_eq!(c.settle(&mut pres, 1.).last(), Some(&1.));
    pres.set_revealed(false, false, c.0);
    assert_eq!(pres.fraction(), 0.);
    pres.set_revealed(false, true, c.0);
    assert!(pres.spring().is_none());
}

#[test]
fn a_snap_stays_in_bounds_and_stops() {
    let mut c = Clock::new();
    let mut m = model();
    c.drag(&mut m, &[4., 12., 16.], 0., DT, true);
    assert!(c.settle(&mut m, 1.).iter().all(|v| (0.0..=1.0).contains(v)));
    assert!(m.is_settled_revealed());
    assert!(!m.advance(c.0 + 1.));
}

#[test]
fn boundary_states_wheel_and_stop_glide() {
    let mut c = Clock::new();
    let mut m = model();
    assert_eq!(m.presentation(), Presentation::Concealed);
    assert_eq!(m.fraction(), 0.0);
    assert!(!m.is_animating());
    assert!(!m.is_settled_revealed());
    assert_eq!(c.event(&mut m, Phase::Began, 0.0, 0.0), Consumed);
    assert_eq!(m.axis(), Axis::Undecided);
    assert_eq!(c.send(&mut m, Phase::Changed, 15.0, 4.0, Momentum::None, true, DT, 0.0), Consumed);
    assert_eq!(m.axis(), Axis::Vertical);
    assert_eq!(c.event(&mut m, Phase::Stationary, 0.0, 0.0), Consumed);
    assert!(m.is_tracking());
    assert_eq!(m.presentation(), Presentation::Moving { fraction: 0.2, opening: false, tracking: true });
    assert_eq!(c.event(&mut m, Phase::Changed, 60.0, 0.0), Consumed);
    assert_eq!(m.presentation(), Presentation::Moving { fraction: 1.0, opening: true, tracking: true });
    assert_eq!(c.event(&mut m, Phase::Ended, 0.0, 0.0), Consumed);
    assert!(!m.is_tracking());
    assert!(m.is_settled_revealed());
    assert_eq!(m.presentation(), Presentation::Revealed);

    let mut horiz = model();
    assert_eq!(c.send(&mut horiz, Phase::Began, 1.0, 8.0, Momentum::None, true, DT, 0.0), PassThrough);
    assert_eq!(horiz.axis(), Axis::Horizontal);
    assert_eq!(horiz.fraction(), 0.0);

    let mut wheel = model();
    assert_eq!(c.send(&mut wheel, Phase::None, 4.0, 0.0, Momentum::None, false, DT, 40.0), PassThrough);
    assert_eq!(c.send(&mut wheel, Phase::None, 4.0, 0.0, Momentum::None, false, DT, 0.0), Consumed);
    assert!(wheel.is_animating());
    assert_eq!(wheel.spring().map(|s| s.target), Some(1.0));
    near(wheel.spring().map_or(0.0, |s| s.start), c.0, 1e-9);
    assert_eq!(c.send(&mut wheel, Phase::None, 4.0, 0.0, Momentum::Changed, true, DT, 0.0), Consumed);
    assert!(wheel.advance(c.0 + 1.0));
    assert!(!wheel.advance(c.0 + 2.0));
    assert_eq!(wheel.presentation(), Presentation::Revealed);
    wheel.table_did_scroll(40.0, c.0 + 2.0);
    assert_eq!(wheel.spring().map(|s| s.target), Some(0.0));
    near(wheel.spring().map_or(0.0, |s| s.start), c.0 + 2.0, 1e-9);
    wheel.set_revealed(true, false, c.0 + 3.0);
    assert_eq!(wheel.presentation(), Presentation::Revealed);
    wheel.set_enabled(false);
    assert_eq!(c.event(&mut wheel, Phase::Began, -10.0, 0.0), PassThrough);

    let mut g = revealed();
    assert_eq!(g.presentation(), Presentation::Revealed);
    assert_eq!(g.fraction(), 1.0);
    assert!(g.is_settled_revealed());
    assert_eq!(c.drag(&mut g, &[-6.0, -8.0, -10.0], 0.0, DT, true).last(), Some(&Consumed));
    assert!(g.spring().is_none());
    let glide = g.glide().expect("a flick up glides");
    near(glide.from_fraction, 1.0 - 24.0 / SPAN, 1e-9);
    assert!(glide.speed > 350.0);
    assert!(g.is_animating());
    assert_eq!(c.send(&mut g, Phase::None, -12.0, 0.0, Momentum::Began, true, DT, 0.0), Consumed);
    c.0 += 0.3;
    g.advance(c.0);
    let before = g.presentation();
    assert!(g.take_table_delta().is_some_and(|delta| delta > 0.0));
    assert_eq!(g.presentation(), before);
    assert!(g.take_table_delta().is_none());
    assert_eq!(g.presentation(), before);
    assert_eq!(c.event(&mut g, Phase::MayBegin, 0.0, 50.0), PassThrough);
    assert!(g.glide().is_none());
    let _ = c.event(&mut g, Phase::Cancelled, 0.0, 0.0);

    let mut stopped = revealed();
    let _ = c.drag(&mut stopped, &[-6.0, -8.0, -10.0], 0.0, DT, true);
    assert_eq!(c.send(&mut stopped, Phase::None, -2.0, 0.0, Momentum::Ended, true, DT, 0.0), Consumed);
    stopped.stop_glide();
    assert!(stopped.glide().is_none());
    assert!(stopped.take_table_delta().is_none());
    stopped.finish_if_partial(c.0);
    assert!(stopped.spring().is_some());
}
