use crate::number::{least, most};
use crate::path::{Contours, Point};
use std::cmp::Ordering;

#[derive(Clone, Copy, Debug)]
pub struct Edge {
    top: f64,
    x: f64,
    pub slope: f64,
    first: u32,
    pub last: u32,
}

impl Edge {
    #[inline(always)]
    pub fn crossing_unclamped(&self, y: f64) -> f64 {
        self.x + (y - self.top) * self.slope
    }

    #[inline(always)]
    pub fn crossing(&self, y: f64, width: f64) -> f64 {
        let x = self.x + (y - self.top) * self.slope;
        let x = if x < width { x } else { width };
        if x > 0.0 { x } else { 0.0 }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Chain {
    pub first: u32,
    pub last: u32,
    pub edge: u32,
    pub winding: i32,
}

#[derive(Clone, Debug)]
pub struct Chains<const LINES: usize> {
    height: usize,
    lines: Vec<u32>,
    pub edges: Vec<Edge>,
    pub chains: Vec<Chain>,
}

impl<const LINES: usize> Chains<LINES> {
    pub fn new(height: usize) -> Self {
        Self { height, lines: Vec::new(), edges: Vec::new(), chains: Vec::new() }
    }

    pub fn take(&mut self, contours: &Contours) -> usize {
        self.edges.clear();
        self.chains.clear();
        let rows = contours.iter().map(|polygon| self.add(polygon)).sum();
        if !self.chains.is_sorted_by_key(|chain| chain.first) {
            self.chains.sort_unstable_by_key(|chain| chain.first);
        }
        rows
    }

    #[cfg(test)]
    pub fn kept(&self) -> usize {
        self.lines.capacity() + self.edges.capacity() + self.chains.capacity()
    }

    fn add(&mut self, polygon: &[Point]) -> usize {
        let is_finite = polygon.as_flattened().iter().fold(true, |is_finite, value| is_finite & value.is_finite());
        let Some(last) = polygon.last().filter(|_| is_finite) else { return 0 };
        let height = self.height as f64;
        let inside = |y: f64| most(0.0, least(height, y));
        let (mut rows, mut from) = (0, inside(last[1]));
        self.lines.clear();
        self.lines.extend(polygon.iter().map(|point| {
            let y = inside(point[1]);
            let far = (y - from).abs();
            rows += far as u32 as usize + usize::from(far > 0.0);
            from = y;
            let place = y * LINES as f64 - 0.5;
            let line = place as u32;
            line + u32::from(f64::from(line) < place)
        }));
        let Some(turn) = turn(&self.lines) else { return rows };
        let is_down = self.lines[turn] < self.lines[(turn + 1) % polygon.len()];
        let (mut start, mut is_down, mut before) = (self.edges.len(), is_down, turn);
        for at in (turn + 1..polygon.len()).chain(0..=turn) {
            let (from, to, from_line, to_line) = (polygon[before], polygon[at], self.lines[before], self.lines[at]);
            before = at;
            if from_line == to_line {
                continue;
            }
            if (from_line < to_line) != is_down {
                self.close(start, is_down);
                (start, is_down) = (self.edges.len(), !is_down);
            }
            let (high, low) = if is_down { (from, to) } else { (to, from) };
            let slope = (low[0] - high[0]) / (low[1] - high[1]);
            let (first, last) = (from_line.min(to_line), from_line.max(to_line));
            self.edges.push(Edge { top: high[1], x: high[0], slope, first, last });
        }
        self.close(start, is_down);
        rows
    }

    fn close(&mut self, start: usize, is_down: bool) {
        let edges = &mut self.edges[start..];
        if !is_down {
            edges.reverse();
        }
        if let Some((first, last)) = edges.first().zip(edges.last()) {
            let winding = if is_down { 1 } else { -1 };
            self.chains.push(Chain { first: first.first, last: last.last, edge: start as u32, winding });
        }
    }
}

fn turn(lines: &[u32]) -> Option<usize> {
    let mut before = *lines.last()?;
    let mut way = Ordering::Equal;
    for (index, line) in lines.iter().enumerate() {
        let next = line.cmp(&before);
        if next != Ordering::Equal {
            if way == next.reverse() {
                return Some(index - 1);
            }
            way = next;
        }
        before = *line;
    }
    (way != Ordering::Equal).then(|| lines.len() - 1)
}
