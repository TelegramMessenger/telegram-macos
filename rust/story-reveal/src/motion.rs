pub const SPAN: f64 = 75.0;
pub const OMEGA_REVEAL: f64 = 19.0;
pub const OMEGA_COLLAPSE: f64 = 22.0;
const TOLERANCE: f64 = 0.002;
const STOP_SPEED: f64 = 15.0;

/// Swift's `max` and `min`, which choose their own side for -0 and for numbers that are not a number.
pub(crate) fn larger(first: f64, second: f64) -> f64 {
    if second >= first { second } else { first }
}

pub(crate) fn smaller(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}

fn time_constant() -> f64 {
    -0.001 / f64::ln(0.998)
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spring {
    pub omega: f64,
    pub target: f64,
    pub from: f64,
    pub velocity: f64,
    pub start: f64,
}

impl Spring {
    pub fn value(&self, time: f64) -> f64 {
        let t = larger(0.0, time - self.start);
        let x0 = self.from - self.target;
        let b = self.velocity + self.omega * x0;
        let x = (x0 + b * t) * f64::exp(-self.omega * t);
        self.target + x
    }

    pub fn velocity(&self, time: f64) -> f64 {
        let t = larger(0.0, time - self.start);
        let x0 = self.from - self.target;
        let b = self.velocity + self.omega * x0;
        (b - self.omega * (x0 + b * t)) * f64::exp(-self.omega * t)
    }

    pub fn is_settled(&self, time: f64) -> bool {
        (self.value(time) - self.target).abs() <= TOLERANCE && self.velocity(time).abs() < 0.05
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Glide {
    pub start: f64,
    pub from_fraction: f64,
    pub from_offset: f64,
    pub speed: f64,
}

impl Glide {
    pub fn duration(&self) -> f64 {
        time_constant() * f64::ln(larger(1.0, self.speed / STOP_SPEED))
    }

    pub fn distance(&self, time: f64) -> f64 {
        let t = smaller(larger(0.0, time - self.start), self.duration());
        let constant = time_constant();
        self.speed * constant * (1.0 - f64::exp(-t / constant))
    }

    pub fn fraction(&self, time: f64) -> f64 {
        larger(0.0, self.from_fraction - self.distance(time) / SPAN)
    }

    pub fn table_offset(&self, time: f64) -> f64 {
        self.from_offset + larger(0.0, self.distance(time) - self.from_fraction * SPAN)
    }

    pub fn is_finished(&self, time: f64) -> bool {
        time - self.start >= self.duration()
    }
}
