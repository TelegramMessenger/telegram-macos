#![forbid(unsafe_code)]

mod command;
mod geometry;
mod requests;
mod timing;

pub use command::{Argument, Command, Crop, PreviewReply, Trim};
pub use geometry::{Geometry, Rect, Size, Transform};
pub use requests::{Image, ImageLookup, Kind, Requests};
pub use timing::{Frame, FrameSequence, Time, VideoRange};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct NonAsciiName;

fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}
