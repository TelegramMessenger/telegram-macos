#![forbid(unsafe_code)]

mod relay;
mod runs;
mod tabs;

pub use relay::{Follow, Reading, Relay, Take};
pub use runs::{Edge, Placement, Run, Runs, Viewport};
pub use tabs::Tabs;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct NotAscii;

fn ascii(identity: &str) -> Result<&str, NotAscii> {
    identity.is_ascii().then_some(identity).ok_or(NotAscii)
}

fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}
