#![forbid(unsafe_code)]

mod backdrop;
mod block;
mod boxes;
mod colors;
mod paint;
mod plane;
mod turn;

pub use backdrop::Backdrop;
pub use plane::Plane;
pub use turn::Turn;

const MOST_PIXELS: usize = 1 << 24;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Order {
    Bgra,
    Rgba,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Size {
    pub width: usize,
    pub height: usize,
}

impl Size {
    pub fn bytes(self) -> usize {
        let pixels = self.width.saturating_mul(self.height);
        if pixels > MOST_PIXELS { 0 } else { pixels * 4 }
    }

    fn halved(self) -> Self {
        Self { width: self.width.div_ceil(2), height: self.height.div_ceil(2) }
    }

    fn fits(self, whole: Self) -> bool {
        (1..=whole.width).contains(&self.width) && (1..=whole.height).contains(&self.height)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Frame<'a> {
    size: Size,
    y: Plane<'a>,
    u: Plane<'a>,
    v: Plane<'a>,
}

impl<'a> Frame<'a> {
    pub fn new(size: Size, y: Plane<'a>, u: Plane<'a>, v: Plane<'a>) -> Option<Self> {
        if size.bytes() == 0 {
            return None;
        }
        let covered = y.covers(size) && u.covers(size.halved()) && v.covers(size.halved());
        covered.then_some(Self { size, y, u, v })
    }

    pub fn paint(&self, size: Size, turn: Turn, order: Order, picture: &mut [u8]) -> bool {
        if !size.fits(self.size) || picture.len() != size.bytes() {
            return false;
        }
        paint::paint_frame(self, size, turn, order, picture);
        true
    }
}
