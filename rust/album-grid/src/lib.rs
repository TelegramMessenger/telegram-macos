#![forbid(unsafe_code)]

use std::ops::Range;

pub const TOP_LEFT: u8 = 1;
pub const TOP_RIGHT: u8 = 2;
pub const BOTTOM_LEFT: u8 = 4;
pub const BOTTOM_RIGHT: u8 = 8;
const TOP: u8 = TOP_LEFT | TOP_RIGHT;
const BOTTOM: u8 = BOTTOM_LEFT | BOTTOM_RIGHT;
const LEFT: u8 = TOP_LEFT | BOTTOM_LEFT;
const RIGHT: u8 = TOP_RIGHT | BOTTOM_RIGHT;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Frame {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Cell {
    pub aspect_ratio: f64,
    pub frame: Frame,
    pub corners: u8,
}

impl Cell {
    pub fn image_frame(&self) -> Frame {
        let Frame { width, height, .. } = self.frame;
        let dx = min(0.0, width - height * self.aspect_ratio) / 2.0;
        let dy = min(0.0, height - width / self.aspect_ratio) / 2.0;
        Frame { x: dx, y: dy, width: width - 2.0 * dx, height: height - 2.0 * dy }
    }
}

#[derive(Debug, Default, PartialEq)]
pub struct Grid {
    pub cells: Vec<Cell>,
    pub size: Size,
}

#[derive(Clone, Copy)]
pub struct Options {
    pub max_size: Size,
    pub spacing: f64,
    pub min_width: f64,
    pub preview: bool,
    pub scale: f64,
}

fn min(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}

fn max(x: f64, y: f64) -> f64 {
    if y >= x { y } else { x }
}

fn largest(values: impl Iterator<Item = f64>) -> f64 {
    values.reduce(|best, value| if best < value { value } else { best }).unwrap_or(0.0)
}

fn is_square(ratio: f64) -> bool {
    !(ratio > 1.2 || ratio < 0.8)
}

pub fn batches(count: usize, joined: impl Fn(usize, usize) -> bool) -> Vec<Range<usize>> {
    let mut result = Vec::new();
    let mut start = 0;
    while start < count {
        let mut end = start + 1;
        while end < count && end - start < 10 && joined(start, end) {
            end += 1;
        }
        result.push(start..end);
        start = end;
    }
    result
}

fn place(cell: &mut Cell, x: f64, y: f64, width: f64, height: f64, corners: u8) {
    cell.frame = Frame { x: x + min(0.0, width), y: y + min(0.0, height), width: width.abs(), height: height.abs() };
    cell.corners = corners;
}

fn pair(cells: &mut [Cell], average: f64, max_size: Size, spacing: f64) {
    let (first, second) = (cells[0].aspect_ratio, cells[1].aspect_ratio);
    let both_wide = first > 1.2 && second > 1.2;
    let both_square = is_square(first) && is_square(second);
    if both_wide && average > 1.4 * (max_size.width / max_size.height) && second - first < 0.2 {
        let width = max_size.width;
        let height = min(width / first, min(width / second, (max_size.height - spacing) / 2.0));
        place(&mut cells[0], 0.0, 0.0, width, height, TOP);
        place(&mut cells[1], 0.0, height + spacing, width, height, BOTTOM);
    } else if both_wide || both_square {
        let width = (max_size.width - spacing) / 2.0;
        let height = min(width / first, min(width / second, max_size.height));
        place(&mut cells[0], 0.0, 0.0, width, height, LEFT);
        place(&mut cells[1], width + spacing, 0.0, width, height, RIGHT);
    } else {
        let first_width = (max_size.width - spacing) / second / (1.0 / first + 1.0 / second);
        let second_width = max_size.width - first_width - spacing;
        let height = min(max_size.height, min(first_width / first, second_width / second));
        place(&mut cells[0], 0.0, 0.0, first_width, height, LEFT);
        place(&mut cells[1], first_width + spacing, 0.0, second_width, height, RIGHT);
    }
}

fn triple(cells: &mut [Cell], max_size: Size, spacing: f64, min_width: f64) {
    let (first, second, third) = (cells[0].aspect_ratio, cells[1].aspect_ratio, cells[2].aspect_ratio);
    if first < 0.8 {
        let third_height =
            min((max_size.height - spacing) * 0.5, (second * (max_size.width - spacing) / (third + second)).round());
        let second_height = max_size.height - third_height - spacing;
        let right_width = max(
            min_width,
            min((max_size.width - spacing) * 0.5, min(third_height * third, second_height * second).round()),
        );
        let left_width = min(max_size.height * first, max_size.width - spacing - right_width).round();
        place(&mut cells[0], 0.0, 0.0, left_width, max_size.height, LEFT);
        place(&mut cells[1], left_width + spacing, 0.0, right_width, second_height, TOP_RIGHT);
        place(&mut cells[2], left_width + spacing, second_height + spacing, right_width, third_height, BOTTOM_RIGHT);
    } else {
        let width = max_size.width;
        let first_height = min(width / first, (max_size.height - spacing) * 0.66).floor();
        place(&mut cells[0], 0.0, 0.0, width, first_height, TOP);
        let width = (max_size.width - spacing) / 2.0;
        let second_height = min(max_size.height - first_height - spacing, min(width / second, width / third).round());
        place(&mut cells[1], 0.0, first_height + spacing, width, second_height, BOTTOM_LEFT);
        place(&mut cells[2], width + spacing, first_height + spacing, width, second_height, BOTTOM_RIGHT);
    }
}

fn four(cells: &mut [Cell], max_size: Size, spacing: f64, min_width: f64) {
    let [first, second, third, fourth] = [0, 1, 2, 3].map(|i| cells[i].aspect_ratio);
    if first > 1.2 {
        let w = max_size.width;
        let h0 = min(w / first, (max_size.height - spacing) * 0.66);
        place(&mut cells[0], 0.0, 0.0, w, h0, TOP);
        let available = w - 2.0 * spacing;
        let minimum = min(min_width, available / 3.0);
        let natural_height = available / (second + third + fourth);
        let edge = max(minimum, available * 0.33);
        let w0 = min(max(edge, natural_height * second), available - 2.0 * minimum);
        let w2 = min(max(edge, natural_height * fourth), available - w0 - minimum);
        let w1 = available - w0 - w2;
        let h = min(max_size.height - h0 - spacing, natural_height);
        place(&mut cells[1], 0.0, h0 + spacing, w0, h, BOTTOM_LEFT);
        place(&mut cells[2], w0 + spacing, h0 + spacing, w1, h, 0);
        place(&mut cells[3], w0 + w1 + 2.0 * spacing, h0 + spacing, w2, h, BOTTOM_RIGHT);
    } else {
        let h = max_size.height;
        let w0 = min(h * first, (max_size.width - spacing) * 0.6);
        place(&mut cells[0], 0.0, 0.0, w0, h, LEFT);
        let w = (max_size.height - 2.0 * spacing) / (1.0 / second + 1.0 / third + 1.0 / fourth);
        let (h0, h1, h2) = (w / second, w / third, w / fourth);
        let w = min(max_size.width - w0 - spacing, w);
        place(&mut cells[1], w0 + spacing, 0.0, w, h0, TOP_RIGHT);
        place(&mut cells[2], w0 + spacing, h0 + spacing, w, h1, 0);
        place(&mut cells[3], w0 + spacing, h0 + h1 + 2.0 * spacing, w, h2, BOTTOM_RIGHT);
    }
}

struct Search<'a> {
    ratios: &'a [f64],
    max_width: f64,
    spacing: f64,
    min_height: f64,
    target: f64,
    counts: [usize; 4],
    heights: [f64; 4],
    best: ([usize; 4], [f64; 4], usize),
    difference: f64,
}

impl Search<'_> {
    fn rows(&mut self, limits: &[usize], row: usize, start: usize, decreases: bool) {
        if row == limits.len() {
            let heights = &self.heights[..row];
            let total = heights.iter().fold(self.spacing * (row as f64 - 1.0), |sum, height| sum + height);
            let difference = (total - self.target).abs()
                * if decreases { 1.5 } else { 1.0 }
                * if heights.iter().any(|&height| height < self.min_height) { 1.5 } else { 1.0 };
            if difference < self.difference {
                self.best = (self.counts, self.heights, row);
                self.difference = difference;
            }
            return;
        }
        let remaining = self.ratios.len() - start;
        let rows_after = limits.len() - row - 1;
        let minimum = if rows_after == 0 { remaining } else { 1 };
        let Some(spare) = remaining.checked_sub(rows_after) else {
            return;
        };
        let maximum = limits[row].min(spare);
        if minimum > maximum {
            return;
        }
        let mut sum = 0.0;
        for count in 1..=maximum {
            sum += self.ratios[start + count - 1];
            if count < minimum {
                continue;
            }
            let decreases = decreases || row > 0 && self.counts[row - 1] > count;
            self.counts[row] = count;
            self.heights[row] = (self.max_width - (count - 1) as f64 * self.spacing) / sum;
            self.rows(limits, row + 1, start + count, decreases);
        }
    }
}

fn rows(cells: &mut [Cell], average: f64, max_size: Size, spacing: f64, min_height: f64) {
    let mut stack = [0.0; 16];
    let mut heap = Vec::new();
    let ratios: &mut [f64] = if cells.len() <= stack.len() {
        &mut stack[..cells.len()]
    } else {
        heap.resize(cells.len(), 0.0);
        &mut heap
    };
    for (slot, cell) in ratios.iter_mut().zip(cells.iter()) {
        let ratio = if average > 1.1 { max(1.0, cell.aspect_ratio) } else { min(1.0, cell.aspect_ratio) };
        *slot = max(0.66667, min(1.7, ratio));
    }
    let target = max_size.height / 3.0 * 4.0;
    let first_height =
        (max_size.width - (ratios.len() - 1) as f64 * spacing) / ratios.iter().fold(0.0, |sum, ratio| sum + ratio);
    let mut search = Search {
        ratios,
        max_width: max_size.width,
        spacing,
        min_height,
        target,
        counts: [0; 4],
        heights: [0.0; 4],
        best: ([0; 4], [0.0; 4], 0),
        difference: (first_height - target).abs() * if first_height < min_height { 1.5 } else { 1.0 },
    };
    let middle = if average < 0.85 { 4 } else { 3 };
    search.rows(&[3, 3], 0, 0, false);
    search.rows(&[3, middle, 3], 0, 0, false);
    search.rows(&[3, 3, 3, 3], 0, 0, false);

    let (mut counts, mut heights, mut lines) = search.best;
    if lines == 0 {
        (counts[0], heights[0], lines) = (ratios.len(), first_height, 1);
    }
    let mut index = 0;
    let mut y = 0.0;
    for (i, (&count, &height)) in counts.iter().zip(&heights).take(lines).enumerate() {
        let mut x = 0.0;
        for k in 0..count {
            let mut corners = 0;
            if i == 0 {
                corners |= if k == 0 { TOP_LEFT } else { 0 } | if k == count - 1 { TOP_RIGHT } else { 0 };
            }
            if i == lines - 1 {
                corners |= if k == 0 { BOTTOM_LEFT } else { 0 } | if k == count - 1 { BOTTOM_RIGHT } else { 0 };
            }
            let width = ratios[index] * height;
            place(&mut cells[index], x, y, width, height, corners);
            x += width + spacing;
            index += 1;
        }
        y += height + spacing;
    }
}

pub fn grid_into(sizes: &[Size], options: Options, cells: &mut [Cell]) -> Size {
    let Options { max_size, spacing, min_width: minimum_width, preview, scale } = options;
    if sizes.is_empty() || cells.len() != sizes.len() {
        return Size::default();
    }
    for (cell, size) in cells.iter_mut().zip(sizes) {
        let ratio = size.width / size.height;
        let aspect_ratio = if preview || !ratio.is_finite() || ratio <= 0.0 { 1.0 } else { ratio };
        *cell = Cell { aspect_ratio, frame: Frame::default(), corners: 0 };
    }

    if let [size] = sizes {
        place(&mut cells[0], 0.0, 0.0, size.width, size.height, 0);
    } else {
        let mut average = 1.0;
        let mut force = false;
        for cell in cells.iter() {
            average += cell.aspect_ratio;
            force = force || cell.aspect_ratio > 2.0;
        }
        average /= cells.len() as f64;
        let min_side = 70.0;
        match cells.len() {
            2 if !force => pair(cells, average, max_size, spacing),
            3 if !force => triple(cells, max_size, spacing, min_side),
            4 if !force => four(cells, max_size, spacing, min_side),
            count if force || count >= 5 => rows(cells, average, max_size, spacing, min_side),
            _ => {}
        }
    }

    let natural_width = largest(cells.iter().map(|cell| cell.frame.x + cell.frame.width));
    let width = if cells.len() > 1 { max(natural_width, minimum_width) } else { natural_width };
    if width > natural_width {
        let stretch = (width + spacing) / (natural_width + spacing);
        for cell in cells.iter_mut() {
            cell.frame.x *= stretch;
            cell.frame.width = (cell.frame.width + spacing) * stretch - spacing;
        }
    }
    let height = largest(cells.iter().map(|cell| cell.frame.y + cell.frame.height));
    let density = if scale.is_finite() && scale > 0.0 { scale } else { 1.0 };
    let pixel = |value: f64| (value * density).floor() / density;
    for cell in cells.iter_mut() {
        let Frame { x, y, width, height } = cell.frame;
        cell.frame = Frame { x: pixel(x), y: pixel(y), width: pixel(width), height: pixel(height) };
    }
    Size { width: pixel(width), height: pixel(height) }
}

pub fn grid(sizes: &[Size], options: Options) -> Grid {
    let mut cells = vec![Cell { aspect_ratio: 1.0, frame: Frame::default(), corners: 0 }; sizes.len()];
    let size = grid_into(sizes, options, &mut cells);
    Grid { cells, size }
}
