use crate::{Spring, State, larger, smaller};

pub const STEP: f64 = 1.0 / 120.0;
pub const MAXIMUM_DURATION: f64 = 2.0;

#[derive(Clone, Debug, PartialEq)]
pub struct Plan {
    pub from: State,
    pub to: State,
    pub duration: f64,
    target: [f64; 6],
    displacement: [f64; 6],
    speed: [f64; 6],
    springs: [Spring; 6],
}

impl Plan {
    pub fn new(from: State, to: State, velocity: State, expanding: bool) -> Self {
        let (start, target, speed) = (from.values(), to.values(), velocity.values());
        let displacement = std::array::from_fn(|part| start[part] - target[part]);
        let springs = if expanding {
            [Spring::POSITION, Spring::POSITION, Spring::WIDTH, Spring::HEIGHT, Spring::ROUNDNESS, Spring::OPENNESS]
        } else {
            [Spring::COLLAPSE; 6]
        };
        let mut plan = Self { from, to, duration: 0.0, target, displacement, speed, springs };
        let settled = |part: usize| {
            let tolerance = if part < 4 { 0.2 } else { 0.002 };
            plan.springs[part].settling_time(plan.displacement[part], plan.speed[part], tolerance)
        };
        plan.duration = (1..6).map(settled).fold(settled(0), |most, time| if most < time { time } else { most });
        plan
    }

    pub fn state(&self, t: f64) -> State {
        if t.is_nan() || t <= 0.0 {
            return self.from;
        }
        if t >= self.duration {
            return self.to;
        }
        let mut state = State::from_values(std::array::from_fn(|part| self.target[part] + self.solve(t, part).0));
        state.width = larger(1.0, state.width);
        state.height = larger(1.0, state.height);
        state
    }

    pub fn velocity(&self, t: f64) -> State {
        if t < self.duration {
            State::from_values(std::array::from_fn(|part| self.solve(t, part).1))
        } else {
            State::default()
        }
    }

    pub fn times(&self) -> Vec<f64> {
        if self.duration <= 0.0 {
            return vec![0.0];
        }
        let steps = ((self.duration / STEP).ceil() as usize).max(1);
        (0..=steps).map(|step| smaller(self.duration, step as f64 * STEP)).collect()
    }

    fn solve(&self, t: f64, part: usize) -> (f64, f64) {
        self.springs[part].solve(t, self.displacement[part], self.speed[part])
    }
}
