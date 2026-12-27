#[derive(Clone, Copy, Debug)]
pub struct Shape {
    pub hop: usize,
    pub reach: usize,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Place {
    pub stored: usize,
    pub overlaps: bool,
    at: f64,
}

pub struct Grain {
    pub pulled: usize,
    pub nominal: usize,
    pub dropped: usize,
}

impl Place {
    pub fn next(&mut self, shape: Shape, rate: f64) -> Grain {
        let nominal = self.at.round() as usize;
        let needed = 2 * shape.hop + if self.overlaps { nominal + shape.reach } else { 0 };
        let pulled = if self.stored < needed { shape.hop.max(needed - self.stored) } else { 0 };
        self.stored += pulled;
        self.at += shape.hop as f64 * rate;
        let passed = if self.overlaps { self.at.round() as usize } else { 0 };
        let dropped = passed.saturating_sub(shape.reach).min(self.stored);
        self.stored -= dropped;
        self.at -= dropped as f64;
        self.overlaps = true;
        Grain { pulled, nominal, dropped }
    }

    pub fn stop(&mut self) -> usize {
        let dropped = if self.overlaps { (self.at.round() as usize).min(self.stored) } else { 0 };
        *self = Self { stored: self.stored - dropped, ..Self::default() };
        dropped
    }
}
