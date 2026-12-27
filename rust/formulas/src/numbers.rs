#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

impl Point {
    pub(crate) fn moved(self, by: Self, x: f64, y: f64) -> Self {
        Self { x: self.x + by.x + x, y: self.y + by.y + y }
    }
}

pub(crate) fn least(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}

pub(crate) fn most(first: f64, second: f64) -> f64 {
    if second >= first { second } else { first }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Bounds {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Default for Bounds {
    fn default() -> Self {
        Self { x: f64::INFINITY, y: f64::INFINITY, width: 0.0, height: 0.0 }
    }
}

impl Bounds {
    pub(crate) const ZERO: Self = Self { x: 0.0, y: 0.0, width: 0.0, height: 0.0 };

    fn is_missing(self) -> bool {
        self.x == f64::INFINITY || self.y == f64::INFINITY
    }

    pub(crate) fn right(self) -> f64 {
        self.x + self.width
    }

    pub(crate) fn top(self) -> f64 {
        self.y + self.height
    }

    pub(crate) fn ascent(self) -> f64 {
        most(0.0, self.top())
    }

    pub(crate) fn descent(self) -> f64 {
        most(0.0, -self.y)
    }

    pub(crate) fn moved(self, x: f64) -> Self {
        Self { x: self.x + x, ..self }
    }

    pub(crate) fn joined(self, other: Self) -> Self {
        if self.is_missing() {
            return other;
        }
        if other.is_missing() {
            return self;
        }
        let (x, y) = (least(self.x, other.x), least(self.y, other.y));
        Self { x, y, width: most(self.right(), other.right()) - x, height: most(self.top(), other.top()) - y }
    }

    pub(crate) fn scaled_by_edges(self, unit: f64) -> Self {
        if self.is_missing() {
            return self;
        }
        let (x, y) = (self.x * unit, self.y * unit);
        Self { x, y, width: self.right() * unit - x, height: self.top() * unit - y }
    }

    pub(crate) fn scaled(self, unit: f64) -> Self {
        if self.is_missing() {
            return Self::ZERO;
        }
        Self { x: self.x * unit, y: self.y * unit, width: self.width * unit, height: self.height * unit }
    }
}
