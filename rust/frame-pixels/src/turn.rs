use std::array::from_fn;

pub const COLUMNS: usize = 128;
const LINES: usize = 32;
const SIDE: usize = 4;

pub type Pixel = [u8; 4];
type Block = [[u32; SIDE]; SIDE];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Turn {
    None,
    Quarter,
    Half,
    ThreeQuarters,
}

pub struct Tile {
    lines: [[Pixel; COLUMNS]; LINES],
    turned: [[Pixel; LINES]; COLUMNS],
}

impl Turn {
    pub fn from_quarters(quarters: i64) -> Self {
        match quarters.rem_euclid(4) {
            0 => Self::None,
            1 => Self::Quarter,
            2 => Self::Half,
            _ => Self::ThreeQuarters,
        }
    }

    pub fn is_sideways(self) -> bool {
        matches!(self, Self::Quarter | Self::ThreeQuarters)
    }

    pub(crate) fn starts_at_the_end(self) -> bool {
        matches!(self, Self::Half | Self::ThreeQuarters)
    }

    pub(crate) fn tile_size(self) -> (usize, usize) {
        if self.is_sideways() { (COLUMNS, LINES) } else { (COLUMNS * LINES / 2, 2) }
    }
}

impl Tile {
    pub fn new() -> Box<Self> {
        Box::new(Self { lines: [[[0; 4]; COLUMNS]; LINES], turned: [[[0; 4]; LINES]; COLUMNS] })
    }

    pub fn pixels(&mut self) -> &mut [Pixel] {
        self.lines.as_flattened_mut()
    }

    pub fn copy_half_turned(&self, count: usize, rows: &mut [Pixel], width: usize, right: usize) {
        let lines = self.lines.as_flattened().chunks_exact(Turn::Half.tile_size().0);
        for (line, row) in lines.zip(rows.rchunks_exact_mut(width)) {
            for (target, pixel) in row[right..][..count].iter_mut().zip(line[..count].iter().rev()) {
                *target = *pixel;
            }
        }
    }

    pub fn copy_quarter_turned(&mut self, count: usize, rows: &mut [Pixel], height: usize, below: usize) {
        self.transpose::<true>();
        for (line, row) in self.turned.iter().zip(rows.chunks_exact_mut(height)) {
            row[below..][..count].copy_from_slice(&line[LINES - count..]);
        }
    }

    pub fn copy_three_quarters_turned(&mut self, count: usize, rows: &mut [Pixel], height: usize, above: usize) {
        self.transpose::<false>();
        for (line, row) in self.turned.iter().zip(rows.rchunks_exact_mut(height)) {
            row[above..][..count].copy_from_slice(&line[..count]);
        }
    }

    fn transpose<const REVERSE: bool>(&mut self) {
        for (down, lines) in self.lines.as_chunks::<SIDE>().0.iter().enumerate() {
            let down = if REVERSE { LINES / SIDE - 1 - down } else { down };
            let lines: [&[[Pixel; SIDE]]; SIDE] = from_fn(|line| {
                let line = if REVERSE { SIDE - 1 - line } else { line };
                lines[line].as_chunks().0
            });
            for (across, rows) in self.turned.as_chunks_mut::<SIDE>().0.iter_mut().enumerate() {
                let block = transposed(&from_fn(|line| lines[line][across].map(u32::from_ne_bytes)));
                for (row, pixels) in rows.iter_mut().zip(block) {
                    row.as_chunks_mut::<SIDE>().0[down] = pixels.map(u32::to_ne_bytes);
                }
            }
        }
    }
}

#[inline(always)]
fn transposed([a, b, c, d]: &Block) -> Block {
    let ([a, c], [b, d]) = (woven(a, c), woven(b, d));
    let ([a, b], [c, d]) = (woven(&a, &b), woven(&c, &d));
    [a, b, c, d]
}

#[inline(always)]
fn woven([a, b, c, d]: &[u32; SIDE], [e, f, g, h]: &[u32; SIDE]) -> [[u32; SIDE]; 2] {
    [[*a, *e, *b, *f], [*c, *g, *d, *h]]
}
