use std::ops::Range;

use crate::Background;

pub const SAMPLES: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy)]
pub struct Edges {
    pub left: f64,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
}

impl Rect {
    pub fn scaled(&self, scale: f64) -> Edges {
        let (left, top) = (self.x * scale, self.y * scale);
        Edges { left, top, right: left + self.width * scale, bottom: top + self.height * scale }
    }
}

pub struct Canvas {
    pub width: usize,
    pub height: usize,
    pub scale: f64,
    pub bounds: Rect,
    pub corners: Corners,
}

impl Canvas {
    pub fn new(background: &Background) -> Option<Self> {
        let scale = background.scale;
        let (width, height) = (background.width * scale, background.height * scale);
        if !(width > 0.0 && height > 0.0) {
            return None;
        }
        Some(Self {
            width: width.ceil() as usize,
            height: height.ceil() as usize,
            scale,
            bounds: Rect { x: 0.0, y: 0.0, width: background.width, height: background.height },
            corners: Corners { width: width as f32, height: height as f32, radius: (background.corner_radius * scale) as f32 },
        })
    }
}

pub fn floor(value: f64) -> i64 {
    let whole = value as i64;
    whole.saturating_sub(i64::from(value < whole as f64))
}

pub fn ceil(value: f64) -> i64 {
    let whole = value as i64;
    whole.saturating_add(i64::from(value > whole as f64))
}

pub fn covering(start: f64, end: f64, limit: usize) -> Range<usize> {
    let limit = limit as i64;
    let first = floor(start).clamp(0, limit);
    first as usize..ceil(end).clamp(first, limit) as usize
}

fn inside(start: f64, end: f64, limits: &Range<usize>) -> Range<usize> {
    let (low, high) = (limits.start as i64, limits.end as i64);
    let first = ceil(start).clamp(low, high);
    first as usize..floor(end).clamp(first, high) as usize
}

pub fn clamped(range: &Range<usize>, limits: &Range<usize>) -> Range<usize> {
    range.start.clamp(limits.start, limits.end)..range.end.clamp(limits.start, limits.end)
}

fn coverage(pixel: usize, start: f64, end: f64) -> f32 {
    let pixel = pixel as f64;
    (end.min(pixel + 1.0) - start.max(pixel)).max(0.0) as f32
}

pub struct Area {
    pub columns: Range<usize>,
    pub rows: Range<usize>,
    inside: Range<usize>,
    edges: Edges,
}

impl Area {
    pub fn new(clip: &Rect, canvas: &Canvas) -> Self {
        let edges = clip.scaled(canvas.scale);
        let columns = covering(edges.left, edges.right, canvas.width);
        Self { inside: inside(edges.left, edges.right, &columns), rows: covering(edges.top, edges.bottom, canvas.height), columns, edges }
    }

    pub fn row(&self, row: usize, corners: &CornerRow) -> AreaRow {
        let vertical = coverage(row, self.edges.top, self.edges.bottom);
        let start = self.columns.start;
        let solid = if vertical < 1.0 { start..start } else { clamped(&corners.solid, &self.inside) };
        AreaRow { vertical, solid }
    }

    pub fn horizontal(&self, column: usize) -> f32 {
        coverage(column, self.edges.left, self.edges.right)
    }
}

pub struct AreaRow {
    pub vertical: f32,
    pub solid: Range<usize>,
}

pub struct Corners {
    width: f32,
    height: f32,
    radius: f32,
}

pub struct CornerRow {
    left: [f32; SAMPLES],
    right: [f32; SAMPLES],
    pub solid: Range<usize>,
    pub touched: Range<usize>,
}

impl Corners {
    pub fn row(&self, row: usize) -> CornerRow {
        let (width, height, radius, top) = (self.width, self.height, self.radius, row as f32);
        if top + 0.9375 < height && (radius <= 0.0 || (top + 0.0625 >= radius && top + 0.9375 <= height - radius)) {
            return CornerRow {
                left: [0.0; SAMPLES],
                right: [width; SAMPLES],
                solid: 0..width as usize,
                touched: 0..width.ceil() as usize,
            };
        }
        let (mut left, mut right) = ([0.0; SAMPLES], [0.0; SAMPLES]);
        for sample in 0..SAMPLES {
            let y = top + (0.0625 + 0.125 * sample as f32);
            if y < height {
                let depth = (radius - y.min(height - y)).max(0.0);
                left[sample] = radius - (radius * radius - depth * depth).sqrt();
                right[sample] = width - left[sample];
            }
        }
        let touched = left.iter().fold(width, |least: f32, value| least.min(*value)) as usize
            ..right.iter().fold(0.0, |most: f32, value| most.max(*value)).ceil() as usize;
        let start = left.iter().fold(0.0, |most: f32, value| most.max(*value)).ceil() as usize;
        let end = right.iter().fold(width, |least: f32, value| least.min(*value)) as usize;
        CornerRow { left, right, solid: start..end.max(start), touched }
    }
}

impl CornerRow {
    pub fn coverage(&self, column: usize) -> f32 {
        if self.solid.contains(&column) {
            return 1.0;
        }
        let start = column as f32;
        let mut sum = 0.0;
        for sample in 0..SAMPLES {
            sum += (self.right[sample].min(start + 1.0) - self.left[sample].max(start)).max(0.0);
        }
        sum / SAMPLES as f32
    }
}
