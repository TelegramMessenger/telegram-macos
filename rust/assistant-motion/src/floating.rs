use crate::{Point, Rect, Size, Vector, swift_max, swift_min};

const STIFFNESS: f64 = 210.0;
const DAMPING: f64 = 15.0;
const STRETCH_STIFFNESS: f64 = 340.0;
const STRETCH_DAMPING: f64 = 9.0;
const MAX_STRETCH: f64 = 0.32;
const STRETCH_PER_SPEED: f64 = 0.00028;
const MOMENTUM: f64 = 0.11;

#[inline(always)]
fn hypot_lt(dx: f64, dy: f64, limit: f64) -> bool {
    let ax = dx.abs();
    let ay = dy.abs();
    if ax >= limit || ay >= limit {
        return false;
    }
    let safe = limit * 0.7;
    if ax < safe && ay < safe {
        return true;
    }
    dx.hypot(dy) < limit
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Deformation {
    pub angle: f64,
    pub along: f64,
    pub across: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct AIFloatingPhysics {
    pub position: Point,
    pub velocity: Vector,
    pub target: Option<Point>,
    pub stretch: Vector,
    stretch_velocity: Vector,
    is_dragging: bool,
}

impl AIFloatingPhysics {
    pub const fn new(position: Point) -> Self {
        Self {
            position,
            velocity: Vector::ZERO,
            target: None,
            stretch: Vector::ZERO,
            stretch_velocity: Vector::ZERO,
            is_dragging: false,
        }
    }

    #[inline]
    pub fn begin_drag(&mut self) {
        self.is_dragging = true;
        self.target = None;
        self.velocity = Vector::ZERO;
    }

    #[inline]
    pub fn drag(&mut self, point: Point, dt: f64) {
        if dt > 0.0 {
            let instant = Vector::new((point.x - self.position.x) / dt, (point.y - self.position.y) / dt);
            self.velocity = Vector::new(
                self.velocity.dx * 0.35 + instant.dx * 0.65,
                self.velocity.dy * 0.35 + instant.dy * 0.65,
            );
        }
        self.position = point;
    }

    #[inline]
    pub fn release(&mut self, bounds: Rect, size: Size, margin: f64) {
        self.is_dragging = false;
        let projected = Point::new(
            self.position.x + self.velocity.dx * MOMENTUM,
            self.position.y + self.velocity.dy * MOMENTUM,
        );
        self.target = Some(Self::clamp(projected, bounds, size, margin));
    }

    #[inline]
    pub fn settle(&mut self, bounds: Rect, size: Size, margin: f64) {
        let base = self.target.unwrap_or(self.position);
        let clamped = Self::clamp(base, bounds, size, margin);
        if clamped.x != base.x || clamped.y != base.y {
            self.target = Some(clamped);
        }
    }

    #[inline]
    pub fn jolt(&mut self, impulse: Vector) {
        self.stretch_velocity.dx += impulse.dx;
        self.stretch_velocity.dy += impulse.dy;
    }

    #[inline]
    pub fn clamp(point: Point, bounds: Rect, size: Size, margin: f64) -> Point {
        let min_x = bounds.x + margin + size.width / 2.0;
        let max_x = (bounds.x + bounds.width) - margin - size.width / 2.0;
        let min_y = bounds.y + margin + size.height / 2.0;
        let max_y = (bounds.y + bounds.height) - margin - size.height / 2.0;
        let x = if max_x < min_x {
            bounds.x + bounds.width / 2.0
        } else {
            swift_min(swift_max(point.x, min_x), max_x)
        };
        let y = if max_y < min_y {
            bounds.y + bounds.height / 2.0
        } else {
            swift_min(swift_max(point.y, min_y), max_y)
        };
        Point::new(x, y)
    }

    #[inline(always)]
    fn stretch_target(&self) -> Vector {
        if self.velocity.dx.abs() <= 0.7 && self.velocity.dy.abs() <= 0.7 {
            return Vector::ZERO;
        }
        let speed = self.velocity.length_hypot();
        if !(speed > 1.0) {
            return Vector::ZERO;
        }
        let amount = swift_min(MAX_STRETCH, speed * STRETCH_PER_SPEED);
        Vector::new(self.velocity.dx / speed * amount, self.velocity.dy / speed * amount)
    }

    #[inline(always)]
    pub fn step(&mut self, dt: f64) -> bool {
        let dt = swift_min(dt, 1.0 / 30.0);
        if !self.is_dragging {
            if let Some(target) = self.target {
                let ax = STIFFNESS * (target.x - self.position.x) - DAMPING * self.velocity.dx;
                let ay = STIFFNESS * (target.y - self.position.y) - DAMPING * self.velocity.dy;
                self.velocity.dx += ax * dt;
                self.velocity.dy += ay * dt;
                self.position.x += self.velocity.dx * dt;
                self.position.y += self.velocity.dy * dt;
            }
        } else {
            self.velocity = Vector::new(self.velocity.dx * 0.82, self.velocity.dy * 0.82);
        }
        let goal = self.stretch_target();
        let sx = STRETCH_STIFFNESS * (goal.dx - self.stretch.dx) - STRETCH_DAMPING * self.stretch_velocity.dx;
        let sy = STRETCH_STIFFNESS * (goal.dy - self.stretch.dy) - STRETCH_DAMPING * self.stretch_velocity.dy;
        self.stretch_velocity.dx += sx * dt;
        self.stretch_velocity.dy += sy * dt;
        self.stretch.dx += self.stretch_velocity.dx * dt;
        self.stretch.dy += self.stretch_velocity.dy * dt;
        let resting = !self.is_dragging && self.is_at_rest();
        if resting {
            self.position = self.target.unwrap_or(self.position);
            self.velocity = Vector::ZERO;
            self.stretch = Vector::ZERO;
            self.stretch_velocity = Vector::ZERO;
        }
        !resting
    }

    #[inline(always)]
    pub fn is_at_rest(&self) -> bool {
        let offset_ok = match self.target {
            Some(t) => hypot_lt(t.x - self.position.x, t.y - self.position.y, 0.3),
            None => true,
        };
        offset_ok
            && hypot_lt(self.velocity.dx, self.velocity.dy, 4.0)
            && hypot_lt(self.stretch.dx, self.stretch.dy, 0.002)
            && hypot_lt(self.stretch_velocity.dx, self.stretch_velocity.dy, 0.02)
    }

    #[inline(always)]
    pub fn deformation(&self) -> Deformation {
        if self.stretch.dx.abs() <= 0.00035 && self.stretch.dy.abs() <= 0.00035 {
            return Deformation { angle: 0.0, along: 1.0, across: 1.0 };
        }
        let amount = self.stretch.length_hypot();
        if !(amount > 0.0005) {
            return Deformation { angle: 0.0, along: 1.0, across: 1.0 };
        }
        let along = 1.0 + amount;
        Deformation {
            angle: self.stretch.dy.atan2(self.stretch.dx),
            along,
            across: 1.0 / along.sqrt(),
        }
    }
}
