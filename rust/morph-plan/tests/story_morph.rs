use telegram_morph_plan::{Plan, Rect, Spring, State};

fn near(actual: f64, expected: f64, accuracy: f64) {
    assert!((actual - expected).abs() <= accuracy, "{actual} != {expected} ± {accuracy}");
}

// An independent fourth-order numerical integration of the spring equation.
fn integrate(spring: Spring, mut x: f64, mut v: f64, until: f64) -> (f64, f64) {
    let k = spring.omega * spring.omega;
    let c = 2.0 * spring.damping * spring.omega;
    let acceleration = |x: f64, v: f64| -k * x - c * v;
    let dt = 1e-5;
    let mut time = 0.0;
    while time < until - dt / 2.0 {
        let (k1x, k1v) = (v, acceleration(x, v));
        let (k2x, k2v) = (v + 0.5 * dt * k1v, acceleration(x + 0.5 * dt * k1x, v + 0.5 * dt * k1v));
        let (k3x, k3v) = (v + 0.5 * dt * k2v, acceleration(x + 0.5 * dt * k2x, v + 0.5 * dt * k2v));
        let (k4x, k4v) = (v + dt * k3v, acceleration(x + dt * k3x, v + dt * k3v));
        x += dt / 6.0 * (k1x + 2.0 * k2x + 2.0 * k3x + k4x);
        v += dt / 6.0 * (k1v + 2.0 * k2v + 2.0 * k3v + k4v);
        time += dt;
    }
    (x, v)
}

#[test]
fn analytic_solution_matches_numerical_integration() {
    let springs = [Spring::POSITION, Spring::WIDTH, Spring::HEIGHT, Spring::ROUNDNESS, Spring::OPENNESS,
        Spring::COLLAPSE, Spring { omega: 10.0, damping: 1.6 }];
    for spring in springs {
        for (x0, v0) in [(100.0, 0.0), (-37.5, 800.0), (250.0, -1200.0), (0.0, 300.0)] {
            for t in [0.016, 0.05, 0.13, 0.31, 0.6] {
                let (x, v) = spring.solve(t, x0, v0);
                let (numeric_x, numeric_v) = integrate(spring, x0, v0, t);
                assert!((x - numeric_x).abs() <= 1e-4, "x {spring:?} x0={x0} v0={v0} t={t}: {x} != {numeric_x}");
                assert!((v - numeric_v).abs() <= 1e-3, "v {spring:?} x0={x0} v0={v0} t={t}: {v} != {numeric_v}");
            }
        }
    }
}

fn overshoot(spring: Spring) -> f64 {
    let (mut minimum, mut t) = (1.0_f64, 0.0);
    while t < 2.0 {
        minimum = minimum.min(spring.solve(t, 1.0, 0.0).0);
        t += 0.0005;
    }
    -minimum
}

#[test]
fn expand_springs_bounce_like_a_context_menu_and_collapse_lands_without_bounce() {
    assert!(overshoot(Spring::WIDTH) > 0.01);
    assert!(overshoot(Spring::WIDTH) < 0.05);
    assert!(overshoot(Spring::HEIGHT) > 0.01);
    assert!(overshoot(Spring::HEIGHT) < 0.05);
    assert!(overshoot(Spring::POSITION) < 0.012);
    near(overshoot(Spring::OPENNESS), 0.0, 1e-9);
    near(overshoot(Spring::COLLAPSE), 0.0, 1e-9);
}

#[test]
fn settling_time_is_the_last_excursion_outside_tolerance() {
    for spring in [Spring::WIDTH, Spring::HEIGHT, Spring::COLLAPSE] {
        let settle = spring.settling_time(600.0, 0.0, 0.2);
        assert!(settle > 0.1);
        let mut t = settle;
        while t < settle + 1.5 {
            assert!(spring.solve(t, 600.0, 0.0).0.abs() <= 0.2 + 1e-9);
            t += 0.0005;
        }
    }
    assert_eq!(Spring::COLLAPSE.settling_time(0.1, 0.0, 0.2), 0.0);
}

const AVATAR: Rect = Rect { x: 32.0, y: 410.0, width: 50.0, height: 50.0 };
const STORY: Rect = Rect { x: 397.5, y: 20.0, width: 405.0, height: 720.0 };

fn open_plan() -> Plan {
    Plan::new(State::from_rect(AVATAR, 25.0, 0.0), State::from_rect(STORY, 10.0, 1.0), State::default(), true)
}

#[test]
fn plan_settles_and_velocity_is_the_derivative() {
    let plan = open_plan();
    assert_eq!(plan.state(0.0), plan.from);
    assert_eq!(plan.state(plan.duration), plan.to);
    let mut t = plan.duration * 0.98;
    while t < plan.duration {
        let state = plan.state(t);
        near(state.height, plan.to.height, 0.25);
        near(state.center_x, plan.to.center_x, 0.25);
        t += 0.001;
    }
    // As in Swift stride(from: 0.01, to: duration - 0.01, by: 0.037).
    for step in 0.. {
        let t = 0.01 + f64::from(step) * 0.037;
        if t >= plan.duration - 0.01 { break; }
        let h = 1e-6;
        let numeric = (plan.state(t + h).height - plan.state(t - h).height) / (2.0 * h);
        near(plan.velocity(t).height, numeric, numeric.abs() * 1e-4 + 1e-2);
    }
}

#[test]
fn interrupted_open_reverses_with_continuous_position_and_velocity() {
    let open = open_plan();
    for interrupt_at in [0.02, 0.08, 0.16, 0.3] {
        let state = open.state(interrupt_at);
        let velocity = open.velocity(interrupt_at);
        let close = Plan::new(state, State::from_rect(AVATAR, 25.0, 0.0), velocity, false);
        assert_eq!(close.state(0.0), state);
        assert_eq!(close.velocity(0.0), velocity);
        let dt = 1.0 / 2000.0;
        let after = close.state(dt);
        let spring = Spring::COLLAPSE;
        let predicted = |x: f64, v: f64, target: f64| {
            let acceleration = -spring.omega * spring.omega * (x - target) - 2.0 * spring.damping * spring.omega * v;
            x + v * dt + 0.5 * acceleration * dt * dt
        };
        near(after.center_x, predicted(state.center_x, velocity.center_x, AVATAR.x + AVATAR.width / 2.0), 0.01);
        near(after.center_y, predicted(state.center_y, velocity.center_y, AVATAR.y + AVATAR.height / 2.0), 0.01);
        assert_eq!(close.state(close.duration).rect(), AVATAR);
        assert!(close.duration < 0.6);
    }
}
