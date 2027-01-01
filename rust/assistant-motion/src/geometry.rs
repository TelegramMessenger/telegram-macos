use crate::{Point, Rect};

pub(crate) fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

pub(crate) fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

impl Rect {
    pub(crate) fn max_x(&self) -> f64 {
        self.x + self.width
    }

    pub(crate) fn max_y(&self) -> f64 {
        self.y + self.height
    }

    pub(crate) fn mid_x(&self) -> f64 {
        self.x + self.width / 2.0
    }

    pub(crate) fn mid_y(&self) -> f64 {
        self.y + self.height / 2.0
    }

    pub(crate) fn is_empty(&self) -> bool {
        self.width <= 0.0 || self.height <= 0.0
    }

    pub(crate) fn inset(&self, by: f64) -> Self {
        Self::new(self.x + by, self.y + by, self.width - by * 2.0, self.height - by * 2.0)
    }

    pub(crate) fn union(&self, other: Self) -> Self {
        match (self.is_empty(), other.is_empty()) {
            (true, true) => Self::ZERO,
            (true, false) => other,
            (false, true) => *self,
            (false, false) => self.around(other),
        }
    }

    pub(crate) fn around(&self, other: Self) -> Self {
        let (x, y) = (smaller(self.x, other.x), smaller(self.y, other.y));
        let right = larger(self.max_x(), other.max_x());
        let bottom = larger(self.max_y(), other.max_y());
        Self::new(x, y, right - x, bottom - y)
    }

    pub(crate) fn normalized(&self) -> Self {
        if self.x == f64::INFINITY || self.y == f64::INFINITY {
            return Self::new(f64::INFINITY, f64::INFINITY, 0.0, 0.0);
        }
        let x = self.x + smaller(0.0, self.width);
        let y = self.y + smaller(0.0, self.height);
        Self::new(x, y, self.width.abs(), self.height.abs())
    }

    pub(crate) fn covers(&self, point: Point) -> bool {
        point.x >= self.x && point.y >= self.y && point.x < self.max_x() && point.y < self.max_y()
    }
}
