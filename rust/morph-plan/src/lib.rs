#![forbid(unsafe_code)]

mod plan;
mod spring;
mod state;

pub use plan::{MAXIMUM_DURATION, Plan, STEP};
pub use spring::Spring;
pub use state::{Rect, State};

fn larger(first: f64, second: f64) -> f64 {
    if second >= first { second } else { first }
}

fn smaller(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}
