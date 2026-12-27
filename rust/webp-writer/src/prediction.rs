use crate::block::{Block, Row};
use std::array;

#[derive(Clone, Copy)]
pub struct Edges<const N: usize> {
    pub top: [Row; N],
    pub left: [Row; N],
    pub corner: i32,
    pub has_top: bool,
    pub has_left: bool,
}

fn gradient(top: Row, left: Row, corner: i32) -> Block {
    Block(left.map(|y| top.map(|x| (x + y - corner).clamp(0, 255))))
}

impl<const N: usize> Edges<N> {
    pub fn average(&self) -> i32 {
        let sum = |edge: &[Row; N]| edge.iter().flatten().sum::<i32>();
        let n = N as i32 * 4;
        match (self.has_top, self.has_left) {
            (true, true) => (sum(&self.top) + sum(&self.left) + n) / (2 * n),
            (true, false) => (sum(&self.top) + n / 2) / n,
            (false, true) => (sum(&self.left) + n / 2) / n,
            _ => 128,
        }
    }

    #[inline]
    pub fn predict(&self, mode: usize, average: i32, index: usize) -> Block {
        let top = self.top[index % N];
        let left = self.left[index / N];
        match mode {
            0 => Block::solid(average),
            1 if self.has_top && self.has_left => gradient(top, left, self.corner),
            1 if self.has_top => Block([top; 4]),
            1 if !self.has_left => Block::solid(129),
            2 => Block([top; 4]),
            _ => Block(left.map(|v| [v; 4])),
        }
    }
}

pub struct SmallEdges([i32; 37]);

impl SmallEdges {
    pub fn new(edges: &Edges<4>, beyond: Row) -> Self {
        let mut pixels = [0; 37];
        for i in 0..16 {
            pixels[15 - i] = edges.left[i / 4][i % 4];
            pixels[17 + i] = edges.top[i / 4][i % 4];
        }
        pixels[16] = edges.corner;
        pixels[33..].copy_from_slice(&beyond);
        Self(pixels)
    }

    fn start(index: usize) -> usize {
        17 + 4 * (index % 4) - 4 * (index / 4)
    }

    pub fn advance(&mut self, index: usize, block: Block) {
        let start = Self::start(index);
        self.0[start - 4..start].copy_from_slice(&block.0[3]);
        if index % 4 == 3 {
            self.0.copy_within(start + 4..start + 8, start)
        } else {
            self.0[start..start + 3].copy_from_slice(&[block.0[2][3], block.0[1][3], block.0[0][3]])
        }
    }

    #[inline]
    pub fn predictions(&self, index: usize) -> [Block; 10] {
        let s = Self::start(index);
        let above: Row = array::from_fn(|i| self.0[s + i]);
        let beyond: Row = array::from_fn(|i| self.0[s + i + 4]);
        let before: Row = array::from_fn(|i| self.0[s - i - 2]);
        let x = self.0[s - 1];
        let [a, b, c, d] = above;
        let [e, f, g, h] = beyond;
        let [i, j, k, l] = before;
        let previous = [x, a, b, c];
        let next = [b, c, d, e];
        let upper = [x, i, j, k];
        let lower = [j, k, l, l];
        let blend = |a: Row, b: Row, c: Row| -> Row { array::from_fn(|i| (a[i] + 2 * b[i] + c[i] + 2) >> 2) };
        let half = |a: Row, b: Row| -> Row { array::from_fn(|i| (a[i] + b[i] + 1) >> 1) };
        let top = blend(previous, above, next);
        let side = blend(upper, before, lower);
        let edge = (a + 2 * x + i + 2) >> 2;
        let [t, u, v, _] = top;
        let [p, q, r, _] = side;
        let down = [edge, t, u, v];
        let top_half = half(previous, above);
        let [m, n, o, z] = half(upper, before);
        let [a1, b1, c1, _] = blend(above, next, [c, d, e, f]);
        let far = blend([d, e, f, g], beyond, [f, g, h, h]);
        let [d1, e1, f1, _] = far;
        let next_half = half(above, next);
        let [j1, k1, l1, _] = blend(before, lower, [k, l, l, l]);
        let [j2, k2, l2, _] = half(before, lower);
        [
            Block::solid((above.iter().chain(&before).sum::<i32>() + 4) >> 3),
            gradient(above, before, x),
            Block([top; 4]),
            Block(side.map(|v| [v; 4])),
            Block([down, [p, edge, t, u], [q, p, edge, t], [r, q, p, edge]]),
            Block([top_half, down, [p, top_half[0], top_half[1], top_half[2]], [q, edge, t, u]]),
            Block([[a1, b1, c1, d1], [b1, c1, d1, e1], [c1, d1, e1, f1], far]),
            Block([next_half, [a1, b1, c1, d1], [next_half[1], next_half[2], next_half[3], e1], [b1, c1, d1, f1]]),
            Block([[m, edge, t, u], [n, p, m, edge], [o, q, n, p], [z, r, o, q]]),
            Block([[j2, j1, k2, k1], [k2, k1, l2, l1], [l2, l1, l, l], [l; 4]]),
        ]
    }
}
