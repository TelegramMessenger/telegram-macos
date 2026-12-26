#![doc = include_str!("../README.md")]
#![forbid(unsafe_code)]

mod blend;
pub mod cff;
mod coverage;
mod font;
mod ink;
mod names;
mod number;
mod path;
mod stroke;

pub use blend::{Blend, light};
pub use coverage::{Coverage, Part, Row, Rows, Rule};
pub use font::{CharacterMap, Outlines, uint};
pub use ink::Ink;
pub use names::STANDARD_NAMES;
pub use path::{Bend, Contours, Line, Lines, Point, area};
pub use stroke::{Cap, Join, Stroke};
