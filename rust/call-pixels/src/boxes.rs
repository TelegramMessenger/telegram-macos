use std::array::from_fn;

use crate::block::{Block, SIDE, transposed};

const PART: usize = 128;
const MOST_COLUMNS: usize = SIDE * SIDE * 4;

type Words = [u16; SIDE];

pub struct Sums {
    pub rows: Vec<[u16; MOST_COLUMNS]>,
    columns: Vec<Words>,
    quads: [[[u16; 4]; PART]; 4],
}

impl Sums {
    pub fn new() -> Box<Self> {
        Box::new(Self {
            rows: vec![[0; MOST_COLUMNS]; SIDE],
            columns: vec![Words::default(); MOST_COLUMNS],
            quads: [[[0; 4]; PART]; 4],
        })
    }

    pub fn turn(&mut self, count: usize) {
        let quads = &mut self.quads;
        for (part, columns) in self.columns[..count].chunks_mut(PART).enumerate() {
            let length = columns.len();
            for (at, quads) in quads.iter_mut().enumerate() {
                weave([0, 4, 8, 12].map(|row| &self.rows[at + row][part * PART..][..length]), &mut quads[..length]);
            }
            weave(
                quads.each_ref().map(|quads| quads[..length].as_flattened()),
                columns.as_flattened_mut().as_chunks_mut().0,
            );
        }
    }

    #[inline(never)]
    pub fn means(&self, edges: &[usize; SIDE + 1], means: &[Means; 2]) -> [Block; SIDE] {
        let least = means[0].width;
        let mut blocks = [Block::default(); SIDE];
        for (block, edges) in blocks.iter_mut().zip(edges.windows(2)) {
            let mut totals = Words::default();
            for column in &self.columns[edges[0]..edges[1]] {
                for at in 0..SIDE {
                    totals[at] += column[at];
                }
            }
            *block = means[usize::from(edges[1] - edges[0] > least)].of(&totals);
        }
        transposed(&blocks)
    }
}

#[inline(never)]
fn weave(rows: [&[u16]; 4], quads: &mut [[u16; 4]]) {
    let count = quads.len();
    let [a, b, c, d] = rows.map(|row| &row[..count]);
    for at in 0..count {
        quads[at] = [a[at], b[at], c[at], d[at]];
    }
}

pub struct Means {
    width: usize,
    counts: Words,
    scales: Words,
}

impl Means {
    pub fn new(width: usize, least: usize, heights: &[usize; SIDE]) -> Self {
        let counts = [least, least + 1].map(|height| (width * height) as u32);
        let scales = counts.map(|count| (65_536 / count).min(65_535) as u16);
        let counts = counts.map(|count| count as u16);
        let taller = heights.map(|height| usize::from(height > least));
        Self { width, counts: taller.map(|at| counts[at]), scales: taller.map(|at| scales[at]) }
    }

    #[inline(always)]
    fn of(&self, totals: &Words) -> Block {
        let mut block = Block::default();
        for at in 0..SIDE {
            let (total, count) = (totals[at] + self.counts[at] / 2, self.counts[at]);
            let below = ((u32::from(total) * u32::from(self.scales[at])) >> 16) as u16;
            let rest = total.wrapping_sub(below.wrapping_mul(count));
            block[at] = (below + u16::from(rest >= count)) as u8;
        }
        block
    }
}

const LOW_BYTES: u32 = 0x00FF_00FF;

#[inline(never)]
pub fn halve(rows: [&[u8]; 2], blocks: &mut [Block]) {
    let [first, second] = rows.map(|row| row.as_chunks::<2>().0.as_chunks::<SIDE>().0);
    for ((block, first), second) in blocks.iter_mut().zip(first).zip(second) {
        let mut totals = Words::default();
        for pairs in [first, second] {
            for at in 0..SIDE {
                totals[at] += u16::from(pairs[at][0]) + u16::from(pairs[at][1]);
            }
        }
        *block = totals.map(|total| ((total + 2) >> 2) as u8);
    }
}

#[inline(never)]
pub fn quarter(rows: [&[u8]; 4], blocks: &mut [Block]) {
    let [first, second, third, fourth] = rows.map(|row| row.as_chunks::<4>().0);
    let bytes = blocks.as_flattened_mut().iter_mut();
    for ((((byte, &first), &second), &third), &fourth) in bytes.zip(first).zip(second).zip(third).zip(fourth) {
        let pairs = [first, second, third, fourth]
            .map(u32::from_le_bytes)
            .map(|four| (four & LOW_BYTES) + (four >> 8 & LOW_BYTES));
        let total = pairs[0] + pairs[1] + pairs[2] + pairs[3];
        *byte = (((total & 0xFFFF) + (total >> 16) + 8) >> 4) as u8;
    }
}

pub fn sum_rows<'a>(row: impl Fn(usize) -> &'a [u8], top: usize, bottom: usize, sums: &mut [u16]) {
    let mut first = top;
    while first < bottom {
        let starts = first == top;
        first += match bottom - first {
            1 => add_rows(from_fn::<_, 1, _>(|at| row(first + at)), sums, starts),
            2 => add_rows(from_fn::<_, 2, _>(|at| row(first + at)), sums, starts),
            3 => add_rows(from_fn::<_, 3, _>(|at| row(first + at)), sums, starts),
            4..8 => add_rows(from_fn::<_, 4, _>(|at| row(first + at)), sums, starts),
            _ => add_rows(from_fn::<_, 8, _>(|at| row(first + at)), sums, starts),
        };
    }
}

#[inline(never)]
fn add_rows<const COUNT: usize>(rows: [&[u8]; COUNT], sums: &mut [u16], starts: bool) -> usize {
    let count = sums.len();
    let mut blocks: [&[Block]; COUNT] = [&[]; COUNT];
    for (blocks, row) in blocks.iter_mut().zip(rows) {
        *blocks = row[..count].as_chunks().0;
    }
    let (sums, last_sums) = sums.as_chunks_mut::<SIDE>();
    for (at, sums) in sums.iter_mut().enumerate() {
        let mut words = if starts { Words::default() } else { *sums };
        for blocks in &blocks {
            for (word, &byte) in words.iter_mut().zip(&blocks[at]) {
                *word += u16::from(byte);
            }
        }
        *sums = words;
    }
    if starts {
        last_sums.fill(0);
    }
    for row in rows {
        for (sum, &byte) in last_sums.iter_mut().zip(&row[count - count % SIDE..count]) {
            *sum += u16::from(byte);
        }
    }
    COUNT
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_mean_is_rounded_like_whole_numbers() {
        for width in 1..=SIDE {
            for least in 1..SIDE {
                for height in [least, least + 1] {
                    let (means, count) = (Means::new(width, least, &[height; SIDE]), width * height);
                    for value in 0..=255 {
                        let first = (value * count).saturating_sub(count / 2);
                        let last = (first + count - 1).min(255 * count);
                        let totals = from_fn(|at| if at == 0 { first as u16 } else { last as u16 });
                        let expected = totals.map(|total| ((usize::from(total) + count / 2) / count) as u8);
                        assert_eq!(means.of(&totals), expected, "{width} {height} {value}");
                    }
                }
            }
        }
    }
}
