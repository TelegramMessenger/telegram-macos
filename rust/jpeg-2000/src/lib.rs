#![forbid(unsafe_code)]

mod arithmetic;
mod block;
mod boxes;
mod codestream;
mod colors;
mod packets;
mod threads;
mod tile;
mod wavelet;

pub use arithmetic::Coder;
pub use colors::{Colors, Picture};
pub use threads::{each, most_threads};
pub use tile::Plane;

use boxes::Container;
use codestream::Codestream;

pub trait Limits {
    fn spend(&mut self, work: usize) -> bool;
    fn hold(&mut self, bytes: usize) -> bool;
}

#[derive(Clone, Copy, Default)]
pub struct Options {
    pub halvings: usize,
    pub indices: bool,
    pub channels: Option<usize>,
}

pub struct Image<'a> {
    stream: Codestream<'a>,
    container: Container<'a>,
}

impl<'a> Image<'a> {
    pub fn open(bytes: &'a [u8]) -> Option<Self> {
        let (container, stream) = Container::read(bytes)?;
        Some(Self { stream: Codestream::read(stream)?, container })
    }

    pub fn size(&self) -> (usize, usize) {
        self.stream.size(0)
    }

    pub fn most_halvings(&self) -> usize {
        self.stream.most_halvings()
    }

    pub fn planes(&self, halvings: usize, limits: &mut impl Limits) -> Option<Vec<Plane>> {
        tile::planes(&self.stream, halvings.min(self.most_halvings()), limits)
    }

    pub fn decode(&self, options: Options, limits: &mut impl Limits) -> Option<Picture> {
        let whole = options.indices || self.container.palette.is_some();
        let halvings = if whole { 0 } else { options.halvings.min(self.most_halvings()) };
        let planes = self.planes(halvings, limits)?;
        colors::picture(&self.stream, &self.container, halvings, options, planes, limits)
    }
}
