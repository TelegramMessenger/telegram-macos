use std::thread;

use crate::color::render;

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct Size {
    pub width: usize,
    pub height: usize,
}

impl Size {
    pub fn bytes(self) -> Option<usize> {
        if !(1..=4096).contains(&self.width) || !(1..=4096).contains(&self.height) {
            return None;
        }
        let uv = self.plane(2);
        Some(self.width * self.height + 2 * uv.width * uv.height)
    }

    fn plane(self, part: usize) -> Size {
        Size { width: self.width.div_ceil(part), height: self.height.div_ceil(part) }
    }
}

#[derive(Clone, Copy)]
pub struct Transform {
    pub matrix: [f64; 4],
    pub translation: [f64; 2],
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Turn {
    None,
    Quarter,
    Half,
    ThreeQuarters,
}

impl Transform {
    pub fn shown(self, current: Turn) -> Option<Turn> {
        match self.matrix {
            [1.0, 0.0, 0.0, 1.0] => Some(current),
            [0.0, 1.0, -1.0, 0.0] => Some(Turn::Quarter),
            [-1.0, 0.0, 0.0, -1.0] => Some(Turn::Half),
            [0.0, -1.0, 1.0, 0.0] => Some(Turn::ThreeQuarters),
            _ => None,
        }
    }

    fn inverse(self) -> Option<Self> {
        let [a, b, c, d] = self.matrix;
        let [x, y] = self.translation;
        let det = a * d - b * c;
        if !det.is_finite() || det == 0.0 {
            return None;
        }
        Some(Self {
            matrix: [d / det, -b / det, -c / det, a / det],
            translation: [(c * y - d * x) / det, (b * x - a * y) / det],
        })
    }
}

const ONE: i32 = 1 << 14;
const LANES: usize = 16;
const SHARE: usize = 1 << 17;
const MOST_WORKERS: usize = 8;

struct Axis {
    pairs: usize,
    first: Vec<usize>,
    weights: Vec<[i16; 2]>,
}

impl Axis {
    fn new(count: usize, edge: usize, scale: f64, offset: f64) -> Option<Self> {
        let bounds = -0.5..=edge as f64 + 0.5;
        if !bounds.contains(&offset) || !bounds.contains(&(offset + scale * count as f64)) {
            return None;
        }
        let reach = scale.abs().max(1.0);
        let width = edge.min((reach * 2.0).ceil() as usize + 1);
        let mut first = Vec::with_capacity(count);
        let mut weights = Vec::with_capacity(count * width);
        let mut parts = vec![0.0; width];
        for i in 0..count {
            let center = (i as f64 + 0.5) * scale + offset - 0.5;
            let start = (center - reach).ceil() as isize;
            let from = start.clamp(0, (edge - width) as isize) as usize;
            first.push(from);
            parts.fill(0.0);
            for p in start..=(center + reach).floor() as isize {
                let index = p.clamp(0, edge as isize - 1) as usize - from;
                parts[index] += (1.0 - (p as f64 - center).abs() / reach).max(0.0);
            }
            let sum: f64 = parts.iter().sum();
            let mut peak = weights.len();
            let mut remaining = ONE;
            for &part in &parts {
                let fixed = (part / sum * ONE as f64).round() as i32;
                weights.push(fixed);
                if fixed > weights[peak] {
                    peak = weights.len() - 1;
                }
                remaining -= fixed;
            }
            weights[peak] += remaining;
        }
        let pair = |pair: &[i32]| [pair[0] as i16, pair.get(1).map_or(0, |&weight| weight as i16)];
        let weights = weights.chunks_exact(width).flat_map(|row| row.chunks(2).map(pair)).collect();
        Some(Self { pairs: width.div_ceil(2), first, weights })
    }

    fn rows(&self) -> impl Iterator<Item = (usize, &[[i16; 2]])> {
        self.first.iter().copied().zip(self.weights.chunks_exact(self.pairs))
    }

    fn shift(&self) -> Option<usize> {
        let mut places = self.rows().map(|(first, weights)| Some(first + only(weights)?));
        let shift = places.next()??;
        places.zip(shift + 1..).all(|(place, next)| place == Some(next)).then_some(shift)
    }
}

fn only(weights: &[[i16; 2]]) -> Option<usize> {
    weights.as_flattened().iter().position(|&weight| i32::from(weight) == ONE)
}

pub fn place(planes: &[u8], size: Size, target: Size, transform: Transform) -> Option<Vec<u8>> {
    let mut result = vec![0; target.bytes()?];
    place_into(planes, size, target, transform, &mut result).then_some(result)
}

pub fn place_into(planes: &[u8], size: Size, target: Size, transform: Transform, result: &mut [u8]) -> bool {
    let (Some(src_bytes), Some(dst_bytes)) = (size.bytes(), target.bytes()) else {
        return false;
    };
    if planes.len() != src_bytes || result.len() != dst_bytes {
        return false;
    }
    let Some(back) = transform.inverse() else {
        return false;
    };
    let [a, b, c, d] = back.matrix;
    let upright = b == 0.0 && c == 0.0;
    if !upright && (a != 0.0 || d != 0.0) {
        return false;
    }
    let (mut input, mut output) = (planes, result);
    for part in [1, 2] {
        let src = size.plane(part);
        let dst = target.plane(part);
        let (cols, rows, sx, sy) = if upright { (dst.width, dst.height, a, d) } else { (dst.height, dst.width, c, b) };
        let Some(across) = Axis::new(cols, src.width, sx, back.translation[0] / part as f64) else {
            return false;
        };
        let Some(down) = Axis::new(rows, src.height, sy, back.translation[1] / part as f64) else {
            return false;
        };
        for _ in 0..part {
            let (plane, rest) = input.split_at(src.width * src.height);
            let (to, next) = output.split_at_mut(cols * rows);
            if upright {
                banded(plane, src.width, &across, &down, to);
            } else {
                resample(plane, src.width, &across, &down, 0, to, false);
            }
            input = rest;
            output = next;
        }
    }
    true
}

fn banded(plane: &[u8], stride: usize, across: &Axis, down: &Axis, out: &mut [u8]) {
    let count = across.first.len();
    let most = (out.len() / SHARE).min(MOST_WORKERS);
    let workers = if most < 2 { 1 } else { thread::available_parallelism().map_or(1, |all| all.get().min(most)) };
    let band = down.first.len().div_ceil(workers);
    render(out.chunks_mut(count * band).enumerate(), |(index, part)| {
        resample(plane, stride, across, down, index * band, part, true);
    });
}

fn resample(plane: &[u8], stride: usize, across: &Axis, down: &Axis, from: usize, out: &mut [u8], upright: bool) {
    let count = across.first.len();
    let span = count.next_multiple_of(LANES);
    let shift = across.shift();
    let mut lines = Lines::new(plane, stride, across, 2 * down.pairs);
    let mut starts = vec![0; 2 * down.pairs];
    let mut row = vec![0; span];
    let mut block = vec![0; LANES * span];
    let mut spare = block.clone();
    for (y, (first, weights)) in down.rows().enumerate().skip(from).take(out.len() / count) {
        let lane = y % LANES;
        let to = if upright { &mut out[(y - from) * count..][..count] } else { &mut block[lane * span..][..count] };
        if let Some(shift) = shift
            && let Some(tap) = only(weights)
        {
            to.copy_from_slice(&plane[(first + tap) * stride + shift..][..count]);
        } else {
            for (tap, (start, &weight)) in starts.iter_mut().zip(weights.as_flattened()).enumerate() {
                if weight != 0 {
                    *start = lines.start(first + tap);
                }
            }
            blend(&lines.data, &starts, weights, &mut row);
            to.copy_from_slice(&row[..count]);
        }
        if !upright && (lane + 1 == LANES || y + 1 == down.first.len()) {
            turn(&mut block, &mut spare);
            for (to, from) in out.chunks_exact_mut(down.first.len()).zip(block.as_chunks::<LANES>().0) {
                to[y - lane..=y].copy_from_slice(&from[..=lane]);
            }
        }
    }
}

struct Lines<'a> {
    plane: &'a [u8],
    stride: usize,
    across: &'a Axis,
    span: usize,
    held: Vec<usize>,
    data: Vec<i16>,
    columns: [Vec<u8>; 2],
    wide: Vec<[i16; LANES]>,
}

impl<'a> Lines<'a> {
    fn new(plane: &'a [u8], stride: usize, across: &'a Axis, taps: usize) -> Self {
        let span = across.first.len().next_multiple_of(LANES);
        let groups = taps / LANES + 2;
        Self {
            plane,
            stride,
            across,
            span,
            held: vec![usize::MAX; groups],
            data: vec![0; groups * LANES * span],
            columns: [vec![0; LANES * (stride + 1)], vec![0; LANES * (stride + 1)]],
            wide: vec![[0; LANES]; stride + 1],
        }
    }

    fn start(&mut self, row: usize) -> usize {
        let group = row / LANES;
        let slot = group % self.held.len();
        if self.held[slot] != group {
            self.held[slot] = group;
            self.fill(group, slot);
        }
        (slot * LANES + row % LANES) * self.span
    }

    fn fill(&mut self, group: usize, slot: usize) {
        let rows = self.plane[group * LANES * self.stride..].chunks_exact(self.stride);
        let [columns, spare] = &mut self.columns;
        for (to, from) in columns.chunks_exact_mut(self.stride + 1).zip(rows) {
            to[..self.stride].copy_from_slice(from);
        }
        turn(columns, spare);
        for (to, &from) in self.wide.as_flattened_mut().iter_mut().zip(&*columns) {
            *to = from.into();
        }
        let data = &mut self.data[slot * LANES * self.span..][..LANES * self.span];
        let mut rows = self.across.rows();
        for x in (0..self.span).step_by(LANES) {
            let mut block = [[0; LANES]; LANES];
            for (to, (first, weights)) in block.iter_mut().zip(&mut rows) {
                squeeze(&self.wide[first..], weights, to);
            }
            turn(block.as_flattened_mut(), [[0; LANES]; LANES].as_flattened_mut());
            for (line, lane) in data.chunks_exact_mut(self.span).zip(&block) {
                line[x..][..LANES].copy_from_slice(lane);
            }
        }
    }
}

#[inline(never)]
fn squeeze(columns: &[[i16; LANES]], weights: &[[i16; 2]], to: &mut [i16; LANES]) {
    let mut sums = [ONE / 2; LANES];
    for ([a, b], weights) in columns.as_chunks::<2>().0.iter().zip(weights) {
        add(&mut sums, a, b, *weights);
    }
    for (to, sum) in to.iter_mut().zip(sums) {
        *to = (sum >> 14).clamp(i16::MIN.into(), i16::MAX.into()) as i16;
    }
}

#[inline(never)]
fn blend(lines: &[i16], starts: &[usize], weights: &[[i16; 2]], row: &mut [u8]) {
    for (x, to) in row.as_chunks_mut::<LANES>().0.iter_mut().enumerate() {
        let mut sums = [ONE / 2; LANES];
        for (starts, weights) in starts.as_chunks::<2>().0.iter().zip(weights) {
            let [a, b] = starts.map(|start| lines[start + x * LANES..].first_chunk().unwrap());
            add(&mut sums, a, b, *weights);
        }
        for (to, sum) in to.iter_mut().zip(sums) {
            *to = (sum >> 14).clamp(0, 255) as u8;
        }
    }
}

#[inline(always)]
fn add(sums: &mut [i32; LANES], a: &[i16; LANES], b: &[i16; LANES], weights: [i16; 2]) {
    for i in 0..LANES {
        sums[i] += i32::from(a[i]) * i32::from(weights[0]) + i32::from(b[i]) * i32::from(weights[1]);
    }
}

fn turn<T: Copy>(rows: &mut [T], spare: &mut [T]) {
    for _ in 0..LANES.ilog2() / 2 {
        join(rows, spare);
        join(spare, rows);
    }
}

fn join<T: Copy>(from: &[T], to: &mut [T]) {
    let (a, b) = from.split_at(from.len() / 2);
    for ((to, a), b) in to.as_chunks_mut::<2>().0.iter_mut().zip(a).zip(b) {
        *to = [*a, *b];
    }
}
