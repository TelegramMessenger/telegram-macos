#![forbid(unsafe_code)]

mod list;
mod reading;
mod viewport;

pub use list::{Edge, Edges, Pacing, ScrollSpeed};
pub use reading::{ReadingMotion, Step};
pub use viewport::{InvalidViewport, Row, RowReach, Viewport};

fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}
