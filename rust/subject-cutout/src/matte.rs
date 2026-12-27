use crate::colors::inverted;
use crate::picture::{Picture, Source, dot};
use crate::{Stop, work};

const RADIUS: usize = 4;
const FRINGE: usize = 3;
const SLACK: f32 = 1e-4;
const ROWS: usize = 64;

pub struct Matte {
    width: usize,
    height: usize,
    near: Vec<[f32; 1]>,
    slopes: Vec<[f32; 4]>,
    sides: Vec<[f32; 6]>,
}

struct Run {
    left: usize,
    right: usize,
    start: usize,
    parts: Vec<f32>,
}

impl Matte {
    pub fn new(picture: &Picture, mask: &[bool]) -> Self {
        let (grid, colors) = (picture.grid, &picture.colors);
        let share = |index: usize| f32::from(u8::from(mask[index]));
        let (mut near, mut slopes, mut sides) = (Vec::new(), Vec::new(), Vec::new());
        let jobs: [Box<dyn FnOnce() + Send>; 3] = [
            Box::new(|| {
                let planes: Vec<_> = (colors.iter().enumerate())
                    .map(|(index, &[x, y, z])| {
                        let alpha = share(index);
                        [x, y, z, x * alpha, y * alpha, z * alpha, alpha]
                    })
                    .collect();
                let shares = grid.smoothed(&planes, RADIUS);
                let planes: Vec<_> =
                    colors.iter().map(|&[x, y, z]| [x * x, y * x, z * x, y * y, y * z, z * z]).collect();
                let products = grid.smoothed(&planes, RADIUS);
                let planes: Vec<_> =
                    shares.iter().zip(&products).map(|(share, products)| slope(share, products)).collect();
                slopes = grid.smoothed(&planes, RADIUS);
            }),
            Box::new(|| {
                let planes: Vec<_> = (colors.iter().enumerate())
                    .map(|(index, &[x, y, z])| {
                        let (alpha, rest) = (share(index), 1.0 - share(index));
                        [x * alpha, y * alpha, z * alpha, x * rest, y * rest, z * rest, alpha]
                    })
                    .collect();
                let sums = grid.smoothed(&planes, RADIUS * 2);
                sides = colors.iter().zip(&sums).map(|(color, sum)| side(*color, sum)).collect();
            }),
            Box::new(|| near = grid.smoothed(&(0..mask.len()).map(|index| [share(index)]).collect::<Vec<_>>(), FRINGE)),
        ];
        work::each(jobs, |job| job());
        Self { width: grid.width, height: grid.height, near, slopes, sides }
    }

    pub fn bgra(&self, source: &Source, stop: Stop) -> Option<Vec<u8>> {
        let runs = self.runs(source.width);
        let mut result = vec![0; source.width * source.height * 4];
        work::each(result.chunks_mut(ROWS * source.width * 4).enumerate(), |(band, rows)| {
            if stop() {
                return;
            }
            let mut line = vec![0.0; self.width];
            for (y, row) in rows.chunks_exact_mut(source.width * 4).enumerate() {
                self.fill(row.as_chunks_mut().0, source, band * ROWS + y, &runs, &mut line);
            }
        });
        (!stop()).then_some(result)
    }

    fn runs(&self, width: usize) -> Vec<Run> {
        let across = self.width as f32 / width as f32;
        let mut runs: Vec<Run> = Vec::with_capacity(self.width);
        for x in 0..width {
            let (left, right, part) = place(x, across, self.width);
            match runs.last_mut() {
                Some(run) if run.left == left => run.parts.push(part),
                _ => runs.push(Run { left, right, start: x, parts: vec![part] }),
            }
        }
        runs
    }

    fn fill(&self, row: &mut [[u8; 4]], source: &Source, y: usize, runs: &[Run], line: &mut [f32]) {
        let (red, blue) = source.channels();
        let (top, bottom, part) = place(y, self.height as f32 / source.height as f32, self.height);
        let (above, below) = (top * self.width, bottom * self.width);
        let rows = self.near[above..][..self.width].iter().zip(&self.near[below..][..self.width]);
        for (line, ([above], [below])) in line.iter_mut().zip(rows) {
            *line = above * (1.0 - part) + below * part;
        }
        let pixels = source.row(y);
        for run in runs {
            let (left, right) = (line[run.left], line[run.right]);
            if left <= 0.0 && right <= 0.0 {
                continue;
            }
            let places = run.start..run.start + run.parts.len();
            let pixels = row[places.clone()].iter_mut().zip(&pixels[places]);
            if left >= 1.0 && right >= 1.0 {
                pixels.for_each(|(target, source)| *target = whole(source, red, blue));
                continue;
            }
            let slopes = [run.left, run.right].map(|x| mixed(&self.slopes[above + x], &self.slopes[below + x], part));
            let sides = [run.left, run.right].map(|x| mixed(&self.sides[above + x], &self.sides[below + x], part));
            for ((target, source), &part) in pixels.zip(&run.parts) {
                let near = left * (1.0 - part) + right * part;
                if near >= 1.0 {
                    *target = whole(source, red, blue);
                } else if near > 0.0 && source[3] > 0 {
                    let color = [source[red], source[1], source[blue]];
                    let slope = mixed(&slopes[0], &slopes[1], part);
                    *target = soft(color, source[3], slope, || mixed(&sides[0], &sides[1], part));
                }
            }
        }
    }
}

fn place(at: usize, scale: f32, count: usize) -> (usize, usize, f32) {
    let place = ((at as f32 + 0.5) * scale - 0.5).max(0.0).min((count - 1) as f32);
    let first = place as usize;
    (first, (first + 1).min(count - 1), place - first as f32)
}

#[inline(always)]
fn mixed<const LANES: usize>(first: &[f32; LANES], second: &[f32; LANES], part: f32) -> [f32; LANES] {
    std::array::from_fn(|lane| first[lane] * (1.0 - part) + second[lane] * part)
}

#[inline(always)]
fn whole(pixel: &[u8; 4], red: usize, blue: usize) -> [u8; 4] {
    let own = pixel[3];
    [own.min(pixel[blue]), own.min(pixel[1]), own.min(pixel[red]), own]
}

fn soft(color: [u8; 3], own: u8, slope: [f32; 4], side: impl FnOnce() -> [f32; 6]) -> [u8; 4] {
    let opacity = f32::from(own);
    let mut color = color.map(|value| f32::from(value) / opacity);
    let guess = dot(color, [slope[0], slope[1], slope[2]]) + slope[3];
    let edge = ((guess - 0.15) / 0.7).clamp(0.0, 1.0);
    let alpha = edge * edge * (3.0 - 2.0 * edge);
    if alpha <= 0.0 {
        return [0; 4];
    }
    if alpha < 1.0 {
        let side = side();
        color = std::array::from_fn(|part| {
            let (front, behind) = (side[part], side[part + 3]);
            front + alpha * (color[part] - alpha * front - (1.0 - alpha) * behind)
        });
    }
    let full = alpha * opacity;
    let byte = |channel: f32| ((channel * full).max(0.0).min(full) + 0.5) as u8;
    [byte(color[2]), byte(color[1]), byte(color[0]), (full + 0.5) as u8]
}

fn slope(share: &[f32; 7], products: &[f32; 6]) -> [f32; 4] {
    let (mean, alpha) = ([share[0], share[1], share[2]], share[6]);
    let part: [f32; 3] = std::array::from_fn(|axis| share[3 + axis] - mean[axis] * alpha);
    let mut rows = [[0, 1, 2], [1, 3, 4], [2, 4, 5]].map(|row| row.map(|at: usize| products[at]));
    for (axis, row) in rows.iter_mut().enumerate() {
        row.iter_mut().zip(mean).for_each(|(value, other)| *value -= other * mean[axis]);
        row[axis] += SLACK;
    }
    let slope = inverted(rows).0.map(|row| dot(row, part));
    [slope[0], slope[1], slope[2], alpha - dot(slope, mean)]
}

fn side(color: [f32; 3], sum: &[f32; 7]) -> [f32; 6] {
    let share = sum[6];
    std::array::from_fn(|lane| match lane {
        0..3 if share > 1e-4 => sum[lane] / share,
        3..6 if share < 0.9999 => sum[lane] / (1.0 - share),
        _ => color[lane % 3],
    })
}
