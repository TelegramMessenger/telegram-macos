#[derive(Clone, Copy)]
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

struct Axis {
    width: usize,
    first: Vec<usize>,
    weights: Vec<i32>,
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
        Some(Self { width, first, weights })
    }

    fn squeeze(&self, row: &[u8], line: &mut [i32]) {
        fn dot(pixels: &[u8], weights: &[i32]) -> i32 {
            pixels.iter().zip(weights).fold(ONE / 2, |acc, (&p, &w)| acc + i32::from(p) * w) >> 14
        }
        for ((target, &first), weights) in line.iter_mut().zip(&self.first).zip(self.weights.chunks_exact(self.width)) {
            let pixels = &row[first..first + self.width];
            *target = match self.width {
                3 => dot(&pixels[..3], &weights[..3]),
                5 => dot(&pixels[..5], &weights[..5]),
                7 => dot(&pixels[..7], &weights[..7]),
                9 => dot(&pixels[..9], &weights[..9]),
                _ => dot(pixels, weights),
            };
        }
    }
}

pub fn place(planes: &[u8], size: Size, target: Size, transform: Transform) -> Option<Vec<u8>> {
    if planes.len() != size.bytes()? {
        return None;
    }
    let back = transform.inverse()?;
    let [a, b, c, d] = back.matrix;
    let upright = b == 0.0 && c == 0.0;
    if !upright && (a != 0.0 || d != 0.0) {
        return None;
    }
    let mut result = vec![0; target.bytes()?];
    let (mut input, mut output) = (planes, result.as_mut_slice());
    for part in [1, 2] {
        let src = size.plane(part);
        let dst = target.plane(part);
        let (cols, rows, sx, sy) = if upright { (dst.width, dst.height, a, d) } else { (dst.height, dst.width, c, b) };
        let across = Axis::new(cols, src.width, sx, back.translation[0] / part as f64)?;
        let down = Axis::new(rows, src.height, sy, back.translation[1] / part as f64)?;
        for _ in 0..part {
            let (plane, rest) = input.split_at(src.width * src.height);
            let (to, next) = output.split_at_mut(cols * rows);
            resample(plane, src.width, &across, &down, to, upright);
            input = rest;
            output = next;
        }
    }
    Some(result)
}

fn resample(plane: &[u8], stride: usize, across: &Axis, down: &Axis, out: &mut [u8], upright: bool) {
    let count = across.first.len();
    let mut held = vec![usize::MAX; down.width];
    let mut lines = vec![0; count * down.width];
    let mut sums = vec![0; count];
    for (y, (&first, weights)) in down.first.iter().zip(down.weights.chunks_exact(down.width)).enumerate() {
        sums.fill(ONE / 2);
        for (tap, &weight) in weights.iter().enumerate() {
            if weight == 0 {
                continue;
            }
            let row = first + tap;
            let slot = row % down.width;
            let line = &mut lines[slot * count..(slot + 1) * count];
            if held[slot] != row {
                across.squeeze(&plane[row * stride..(row + 1) * stride], line);
                held[slot] = row;
            }
            for (s, &v) in sums.iter_mut().zip(line.iter()) {
                *s += v * weight;
            }
        }
        let pixel = |s: i32| (s >> 14).clamp(0, 255) as u8;
        if upright {
            for (p, &s) in out[y * count..(y + 1) * count].iter_mut().zip(&sums) {
                *p = pixel(s);
            }
        } else {
            for (p, &s) in out[y..].iter_mut().step_by(down.first.len()).zip(&sums) {
                *p = pixel(s);
            }
        }
    }
}
