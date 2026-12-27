#![forbid(unsafe_code)]

mod anchor;
mod rows;
mod switch;
mod waiting;

pub use anchor::{ModeAnchor, Scroll, Update, anchor_through, ends, holds, reading_row};
pub use rows::{Frame, Rows};
pub use switch::{Landing, ModeSwitch};
pub use waiting::{Parked, Waiting};

// Swift's `max(a, b)` and `min(a, b)`, which differ from `f64::max` for NaN and signed zeros.
fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}
