use crate::larger;
use std::ops::Range;

const REST: f64 = 0.12;
const FRAME: f64 = 1.0 / 60.0;

#[derive(Default)]
pub struct ScrollSpeed {
    velocity: f64,
    last: Option<(f64, f64)>,
}

impl ScrollSpeed {
    pub fn sampled_at(&self) -> Option<f64> {
        self.last.map(|(time, _)| time)
    }

    pub fn sample(&mut self, offset: f64, now: f64) {
        if let Some((time, previous)) = self.last
            && now > time
        {
            let instant = (offset - previous) / (now - time);
            self.velocity = if now - time > REST { instant } else { self.velocity * 0.5 + instant * 0.5 };
        }
        self.last = Some((now, offset));
    }

    pub fn shift(&mut self, distance: f64) {
        if let Some((_, offset)) = &mut self.last {
            *offset += distance;
        }
    }

    pub fn velocity(&self, now: f64) -> f64 {
        match self.last {
            Some((time, _)) if now - time < REST => self.velocity,
            _ => 0.0,
        }
    }

    pub fn has_momentum(&self, now: f64) -> bool {
        self.velocity(now).abs() > 300.0
    }
}

#[derive(Default)]
pub struct Pacing {
    pub settles_at: f64,
    republish_cost: f64,
    republished_at: f64,
    pub fill_cost: f64,
}

impl Pacing {
    pub fn settle(&mut self, until: f64) {
        self.settles_at = larger(self.settles_at, until);
    }

    pub fn republished(&mut self, start: f64, end: f64) {
        self.republished_at = end;
        self.republish_cost = end - start;
    }

    pub fn republish_delay(&self, now: f64) -> f64 {
        larger(self.republished_at + larger(FRAME, self.republish_cost * 1.5), self.settles_at) - now
    }

    pub fn fill_delay(&self, now: f64) -> f64 {
        larger(larger(FRAME, self.fill_cost * 1.5), self.settles_at - now)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Edge {
    Top,
    Bottom,
}

#[derive(Default)]
pub struct Edges {
    reached_at: f64,
}

impl Edges {
    pub fn reached(&mut self, old: f64, new: f64, shown: Option<Range<usize>>, count: usize, now: f64) -> Option<Edge> {
        let shown = shown?;
        let required = count / 6;
        let edge = if new > old && shown.end >= count - required {
            Edge::Bottom
        } else if new < old && shown.start <= required {
            Edge::Top
        } else {
            return None;
        };
        if now - self.reached_at >= 0.05 {
            self.reached_at = now;
            Some(edge)
        } else {
            None
        }
    }
}
