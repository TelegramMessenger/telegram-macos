use std::array::from_fn;

use crate::Size;
use crate::block::{Block, SIDE};
use crate::boxes::{Means, Sums, halve, quarter, sum_rows};

const MOST_ROWS: usize = 256;

#[derive(Clone, Copy, Debug)]
pub struct Plane<'a> {
    pub bytes: &'a [u8],
    pub stride: usize,
}

impl<'a> Plane<'a> {
    pub(crate) fn row(self, row: usize, width: usize) -> &'a [u8] {
        &self.bytes[row * self.stride..][..width]
    }

    pub(crate) fn offset(self, start: usize, across: bool) -> Self {
        let at = if across { start } else { start * self.stride };
        Self { bytes: &self.bytes[at..], ..self }
    }

    pub(crate) fn covers(&self, size: Size) -> bool {
        self.stride >= size.width
            && self.stride <= i32::MAX as usize
            && self.bytes.len() >= size.width
            && (self.bytes.len() - size.width) / self.stride >= size.height - 1
    }
}

pub struct Shown<'a> {
    plane: Plane<'a>,
    whole: Size,
    pub size: Size,
}

impl<'a> Shown<'a> {
    pub fn new(plane: Plane<'a>, whole: Size, size: Size) -> Self {
        Self { plane, whole, size }
    }

    fn row(&self, row: usize) -> &'a [u8] {
        self.plane.row(row, self.whole.width)
    }

    pub fn read<const COUNT: usize>(
        &self,
        column: usize,
        line: usize,
        lines: &mut [[Block; COUNT]],
        sums: &mut Option<Box<Sums>>,
    ) {
        if self.size == self.whole {
            for (at, blocks) in lines.iter_mut().enumerate() {
                copy(&self.row(line + at)[column..], blocks.as_flattened_mut());
            }
            return;
        }
        let (width, height) = (self.whole.width / self.size.width, self.whole.height / self.size.height);
        if width.max(height) >= SIDE {
            return self.read_large_boxes(column, line, lines, sums.get_or_insert_with(Sums::new));
        }
        let is_even = width * self.size.width == self.whole.width && height * self.size.height == self.whole.height;
        let is_full = column + COUNT * SIDE <= self.size.width;
        if is_even && is_full && width == height && (width == 2 || width == 4) {
            for (at, blocks) in lines.iter_mut().enumerate() {
                let row = |part| &self.row((line + at) * height + part)[column * width..];
                if width == 2 {
                    halve([0, 1].map(row), blocks);
                } else {
                    quarter([0, 1, 2, 3].map(row), blocks);
                }
            }
            return;
        }
        self.read_boxes([width, height], column, line, lines, sums.get_or_insert_with(Sums::new));
    }

    fn read_boxes<const COUNT: usize>(
        &self,
        [width, height]: [usize; 2],
        column: usize,
        line: usize,
        lines: &mut [[Block; COUNT]],
        sums: &mut Sums,
    ) {
        let mut columns = Edges::new(self.whole.width, self.size.width, column);
        let first = columns.next();
        let mut last = 0;
        let edges: [[usize; SIDE + 1]; COUNT] = from_fn(|_| {
            from_fn(|at| {
                if at == 0 {
                    last
                } else {
                    last = columns.next() - first;
                    last
                }
            })
        });
        let count = last.next_multiple_of(SIDE);
        let length = count.min(self.whole.width - first);
        let mut rows = Edges::new(self.whole.height, self.size.height, line);
        let mut bottom = rows.next();
        for lines in lines.chunks_mut(SIDE) {
            let mut heights = [height; SIDE];
            for (sums, height) in sums.rows.iter_mut().zip(&mut heights).take(lines.len()) {
                let top = bottom;
                bottom = rows.next();
                *height = bottom - top;
                sum_rows(|row| &self.row(row)[first..], top, bottom, &mut sums[..length]);
            }
            sums.turn(count);
            let means = [width, width + 1].map(|width| Means::new(width, height, &heights));
            for (at, edges) in edges.iter().enumerate() {
                for (blocks, mean) in lines.iter_mut().zip(sums.means(edges, &means)) {
                    blocks[at] = mean;
                }
            }
        }
    }

    fn read_large_boxes<const COUNT: usize>(
        &self,
        column: usize,
        line: usize,
        lines: &mut [[Block; COUNT]],
        sums: &mut Sums,
    ) {
        let sums = &mut sums.rows[0];
        let most = sums.len();
        let mut columns = Edges::new(self.whole.width, self.size.width, column);
        let first = columns.next();
        let edges: [[usize; SIDE]; COUNT] = from_fn(|_| from_fn(|_| columns.next()));
        let edges = &edges.as_flattened()[..(COUNT * SIDE).min(self.size.width - column)];
        let last = edges[edges.len() - 1];
        let mut rows = Edges::new(self.whole.height, self.size.height, line);
        let mut bottom = rows.next();
        for blocks in lines {
            let top = bottom;
            bottom = rows.next();
            let mut totals = [[0u32; SIDE]; COUNT];
            for left in (first..last).step_by(most) {
                let sums = &mut sums[..(last - left).min(most)];
                for top in (top..bottom).step_by(MOST_ROWS) {
                    sum_rows(|row| &self.row(row)[left..], top, bottom.min(top + MOST_ROWS), sums);
                    let mut start = 0;
                    for (total, &edge) in totals.as_flattened_mut().iter_mut().zip(edges) {
                        let end = edge.saturating_sub(left).min(sums.len());
                        *total += sums[start..end].iter().map(|&sum| u32::from(sum)).sum::<u32>();
                        start = end;
                    }
                }
            }
            let mut left = first;
            for ((byte, &total), &right) in blocks.as_flattened_mut().iter_mut().zip(totals.as_flattened()).zip(edges) {
                let count = ((bottom - top) * (right - left)) as u32;
                *byte = ((total + count / 2) / count) as u8;
                left = right;
            }
        }
    }
}

struct Edges {
    edge: usize,
    rest: usize,
    whole: usize,
    size: usize,
}

impl Edges {
    fn new(whole: usize, size: usize, first: usize) -> Self {
        Self { edge: first * whole / size, rest: first * whole % size, whole, size }
    }

    fn next(&mut self) -> usize {
        let edge = self.edge.min(self.whole);
        self.edge += self.whole / self.size;
        self.rest += self.whole % self.size;
        if self.rest >= self.size {
            self.rest -= self.size;
            self.edge += 1;
        }
        edge
    }
}

#[inline(always)]
fn copy(row: &[u8], bytes: &mut [u8]) {
    if row.len() >= bytes.len() {
        bytes.copy_from_slice(&row[..bytes.len()]);
    } else {
        bytes[..row.len()].copy_from_slice(row);
    }
}
