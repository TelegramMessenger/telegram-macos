#![forbid(unsafe_code)]

mod bubble;
mod click;
mod floating;
mod geometry;
mod pace;
mod planner;
mod soap;
mod viewport;

pub use bubble::{
    AIDuckBubblePhysics, Avatar, Layout, MAX_DEFORMATION, MAX_SUBSTEPS, NODE_COUNT, SUBSTEP,
};
pub use click::{Click, Decision, Source, decide, moved_location, screen_point};
pub use floating::{AIFloatingPhysics, Deformation};
pub use pace::{Pace, Pacer, display_rate};
pub use planner::{
    Clip, EXIT_RATE, Pose, Position, Program, Run, Scene, Style, exit, frame_count, loop_runs, program, sample,
};
pub use soap::{Landing, Membrane, OVERFLOW_ID, Portrait, SoapBubble};
pub use viewport::{Viewport, screen_frame};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

impl Point {
    pub const ZERO: Self = Self { x: 0.0, y: 0.0 };

    #[inline(always)]
    pub const fn new(x: f64, y: f64) -> Self {
        Self { x, y }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

impl Size {
    pub const ZERO: Self = Self { width: 0.0, height: 0.0 };

    #[inline(always)]
    pub const fn new(width: f64, height: f64) -> Self {
        Self { width, height }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub const ZERO: Self = Self { x: 0.0, y: 0.0, width: 0.0, height: 0.0 };

    #[inline(always)]
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self { x, y, width, height }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Vector {
    pub dx: f64,
    pub dy: f64,
}

impl Vector {
    pub const ZERO: Self = Self { dx: 0.0, dy: 0.0 };

    #[inline(always)]
    pub const fn new(dx: f64, dy: f64) -> Self {
        Self { dx, dy }
    }

    #[inline(always)]
    pub fn length_sqrt(self) -> f64 {
        (self.dx * self.dx + self.dy * self.dy).sqrt()
    }

    #[inline(always)]
    pub fn length_hypot(self) -> f64 {
        self.dx.hypot(self.dy)
    }
}

#[inline(always)]
pub(crate) fn swift_min(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

#[inline(always)]
pub(crate) fn swift_max(a: f64, b: f64) -> f64 {
    if b > a { b } else { a }
}
