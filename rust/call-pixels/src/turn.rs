use crate::Size;
use crate::block::{Block, SIDE, transposed};

const HALF_TURN: f32 = f32::from_bits(0x4049_0FDA);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Turn {
    pub(crate) quarter: bool,
    pub(crate) mirrors_columns: bool,
    pub(crate) mirrors_rows: bool,
}

impl Turn {
    pub fn new(angle: f32, horizontal: bool, vertical: bool) -> Option<Self> {
        let (quarter, across, down) = match angle {
            0.0 => (false, false, false),
            _ if angle == HALF_TURN / 2.0 => (true, false, true),
            _ if angle == HALF_TURN => (false, true, true),
            _ if angle == HALF_TURN * 3.0 / 2.0 => (true, true, false),
            _ => return None,
        };
        let (across, down) = (across != horizontal, down != vertical);
        let (mirrors_columns, mirrors_rows) = if quarter { (down, across) } else { (across, down) };
        Some(Self { quarter, mirrors_columns, mirrors_rows })
    }

    pub fn turned(self, size: Size) -> Size {
        if self.quarter { Size { width: size.height, height: size.width } } else { size }
    }
}

pub fn transpose<const COUNT: usize>(
    tile: &[[[Block; COUNT]; SIDE]; COUNT],
    turned: &mut [[[Block; COUNT]; SIDE]; COUNT],
) {
    for (across, turned) in turned.iter_mut().enumerate() {
        for (down, rows) in tile.iter().enumerate() {
            transpose_block(rows, across, turned, down);
        }
    }
}

#[inline(never)]
fn transpose_block<const COUNT: usize>(
    rows: &[[Block; COUNT]; SIDE],
    across: usize,
    turned: &mut [[Block; COUNT]; SIDE],
    down: usize,
) {
    let mut block = [Block::default(); SIDE];
    for at in 0..SIDE {
        block[at] = rows[at][across];
    }
    let block = transposed(&block);
    for at in 0..SIDE {
        turned[at][down] = block[at];
    }
}
