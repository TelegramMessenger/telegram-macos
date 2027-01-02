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
    is_exact: bool,
}

struct Run {
    left: usize,
    right: usize,
    start: usize,
    end: usize,
}

const DIV_255: [f32; 256] = {
    let mut table = [0.0; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = i as f32 / 255.0;
        i += 1;
    }
    table
};

impl Matte {
    pub fn new(picture: &Picture, mask: &[bool], is_exact: bool) -> Self {
        let (grid, colors) = (picture.grid, &picture.colors);
        let share = |index: usize| f32::from(u8::from(mask[index]));
        let fringe = if is_exact { 1 } else { FRINGE };
        let make_shares = || {
            let planes = colors.iter().enumerate().map(|(index, &[x, y, z])| {
                let alpha = share(index);
                [x, y, z, x * alpha, y * alpha, z * alpha, alpha, 0.0]
            });
            grid.smoothed(planes.collect(), RADIUS)
        };
        let make_products = || {
            let planes = colors.iter().map(|&[x, y, z]| [x * x, y * x, z * x, y * y, y * z, z * z, 0.0, 0.0]);
            grid.smoothed(planes.collect(), RADIUS)
        };
        let make_sides = || {
            let planes = colors.iter().enumerate().map(|(index, &[x, y, z])| {
                let alpha = share(index);
                let rest = 1.0 - alpha;
                [x * alpha, y * alpha, z * alpha, x * rest, y * rest, z * rest, alpha, 0.0]
            });
            let sums = grid.smoothed(planes.collect(), RADIUS * 2);
            colors.iter().zip(&sums).map(|(color, sum)| side(*color, sum)).collect::<Vec<_>>()
        };
        let make_near = || grid.smoothed((0..mask.len()).map(|index| [share(index)]).collect(), fringe);
        let (near, slopes, sides) = if work::threads() <= 1 {
            let shares = make_shares();
            let products = make_products();
            let planes: Vec<[f32; 4]> =
                shares.into_iter().zip(products).map(|(share, products)| slope(&share, &products)).collect();
            (make_near(), grid.smoothed(planes, RADIUS), make_sides())
        } else {
            std::thread::scope(|scope| {
                let h_sides = std::thread::Builder::new().spawn_scoped(scope, make_sides).ok();
                let h_products = std::thread::Builder::new().spawn_scoped(scope, make_products).ok();
                let h_near = std::thread::Builder::new().spawn_scoped(scope, make_near).ok();
                let shares = make_shares();
                let products = h_products.and_then(|h| h.join().ok()).unwrap_or_else(make_products);
                let planes: Vec<[f32; 4]> =
                    shares.into_iter().zip(products).map(|(share, products)| slope(&share, &products)).collect();
                let slopes = grid.smoothed(planes, RADIUS);
                let near = h_near.and_then(|h| h.join().ok()).unwrap_or_else(make_near);
                let sides = h_sides.and_then(|h| h.join().ok()).unwrap_or_else(make_sides);
                (near, slopes, sides)
            })
        };
        Self { width: grid.width, height: grid.height, near, slopes, sides, is_exact }
    }

    pub fn bgra(&self, source: &Source, stop: Stop) -> Option<Vec<u8>> {
        let (runs, parts) = self.runs(source.width);
        let mut result = vec![0; source.width * source.height * 4];
        let is_bgra = source.is_bgra;
        work::each(result.chunks_mut(ROWS * source.width * 4).enumerate(), |(band, rows)| {
            if stop() {
                return;
            }
            let mut line = vec![0.0; self.width];
            for (y, row) in rows.chunks_exact_mut(source.width * 4).enumerate() {
                if is_bgra {
                    self.fill::<true>(row.as_chunks_mut().0, source, band * ROWS + y, &runs, &parts, &mut line);
                } else {
                    self.fill::<false>(row.as_chunks_mut().0, source, band * ROWS + y, &runs, &parts, &mut line);
                }
            }
        });
        (!stop()).then_some(result)
    }

    fn runs(&self, width: usize) -> (Vec<Run>, Vec<f32>) {
        let across = self.width as f32 / width as f32;
        let mut runs: Vec<Run> = Vec::with_capacity(self.width);
        let mut parts: Vec<f32> = Vec::with_capacity(width);
        for x in 0..width {
            let (left, right, part) = place(x, across, self.width);
            parts.push(part);
            match runs.last_mut() {
                Some(run) if run.left == left => run.end = x + 1,
                _ => runs.push(Run { left, right, start: x, end: x + 1 }),
            }
        }
        (runs, parts)
    }

    fn fill<const IS_BGRA: bool>(
        &self,
        row: &mut [[u8; 4]],
        source: &Source,
        y: usize,
        runs: &[Run],
        parts: &[f32],
        line: &mut [f32],
    ) {
        let (top, bottom, part) = place(y, self.height as f32 / source.height as f32, self.height);
        let (above, below) = (top * self.width, bottom * self.width);
        let inv_part = 1.0 - part;
        let rows = self.near[above..][..self.width].iter().zip(&self.near[below..][..self.width]);
        for (line, ([above], [below])) in line.iter_mut().zip(rows) {
            *line = above * inv_part + below * part;
        }
        let pixels = source.row(y);
        let mut cached_slope: Option<(usize, [f32; 4])> = None;
        let mut cached_side: Option<(usize, [f32; 6])> = None;
        let mut run_index = 0;
        while run_index < runs.len() {
            let run = &runs[run_index];
            let (left, right) = (line[run.left], line[run.right]);
            if left <= 0.0 && right <= 0.0 {
                run_index += 1;
                continue;
            }
            if left >= 1.0 && right >= 1.0 {
                let start = run.start;
                let mut end = run.end;
                run_index += 1;
                while run_index < runs.len() {
                    let next = &runs[run_index];
                    if line[next.left] >= 1.0 && line[next.right] >= 1.0 {
                        end = next.end;
                        run_index += 1;
                    } else {
                        break;
                    }
                }
                let (dst_chunks, dst_tail) = row[start..end].as_chunks_mut::<4>();
                let (src_chunks, src_tail) = pixels[start..end].as_chunks::<4>();
                for (d, s) in dst_chunks.iter_mut().zip(src_chunks) {
                    if (s[0][3] & s[1][3] & s[2][3] & s[3][3]) == 255 {
                        if IS_BGRA {
                            *d = *s;
                        } else {
                            d[0] = [s[0][2], s[0][1], s[0][0], 255];
                            d[1] = [s[1][2], s[1][1], s[1][0], 255];
                            d[2] = [s[2][2], s[2][1], s[2][0], 255];
                            d[3] = [s[3][2], s[3][1], s[3][0], 255];
                        }
                    } else {
                        d[0] = whole::<IS_BGRA>(&s[0]);
                        d[1] = whole::<IS_BGRA>(&s[1]);
                        d[2] = whole::<IS_BGRA>(&s[2]);
                        d[3] = whole::<IS_BGRA>(&s[3]);
                    }
                }
                for (target, source) in dst_tail.iter_mut().zip(src_tail) {
                    *target = whole::<IS_BGRA>(source);
                }
                continue;
            }
            let dst = &mut row[run.start..run.end];
            let src = &pixels[run.start..run.end];
            let run_parts = &parts[run.start..run.end];
            let slope_left = match cached_slope {
                Some((x, value)) if x == run.left => value,
                _ => mixed_with(&self.slopes[above + run.left], &self.slopes[below + run.left], part, inv_part),
            };
            let slope_right = if run.right == run.left {
                slope_left
            } else {
                mixed_with(&self.slopes[above + run.right], &self.slopes[below + run.right], part, inv_part)
            };
            cached_slope = Some((run.right, slope_right));
            let mut sides: Option<[[f32; 6]; 2]> = None;
            for ((target, source), &part_x) in dst.iter_mut().zip(src).zip(run_parts) {
                let inv_x = 1.0 - part_x;
                let near = left * inv_x + right * part_x;
                if near >= 1.0 || self.is_exact && near > 0.05 {
                    *target = whole::<IS_BGRA>(source);
                } else if near > 0.0 && source[3] > 0 {
                    let color =
                        if IS_BGRA { [source[2], source[1], source[0]] } else { [source[0], source[1], source[2]] };
                    let slope = mixed_with(&slope_left, &slope_right, part_x, inv_x);
                    *target = soft(color, source[3], slope, || {
                        let [side_left, side_right] = *sides.get_or_insert_with(|| {
                            let s_left = match cached_side {
                                Some((x, value)) if x == run.left => value,
                                _ => mixed_with(
                                    &self.sides[above + run.left],
                                    &self.sides[below + run.left],
                                    part,
                                    inv_part,
                                ),
                            };
                            let s_right = if run.right == run.left {
                                s_left
                            } else {
                                mixed_with(
                                    &self.sides[above + run.right],
                                    &self.sides[below + run.right],
                                    part,
                                    inv_part,
                                )
                            };
                            cached_side = Some((run.right, s_right));
                            [s_left, s_right]
                        });
                        mixed_with(&side_left, &side_right, part_x, inv_x)
                    });
                }
            }
            run_index += 1;
        }
    }
}

fn place(at: usize, scale: f32, count: usize) -> (usize, usize, f32) {
    let place = ((at as f32 + 0.5) * scale - 0.5).max(0.0).min((count - 1) as f32);
    let first = place as usize;
    (first, (first + 1).min(count - 1), place - first as f32)
}

#[inline(always)]
fn mixed_with<const LANES: usize>(
    first: &[f32; LANES],
    second: &[f32; LANES],
    part: f32,
    inv_part: f32,
) -> [f32; LANES] {
    std::array::from_fn(|lane| first[lane] * inv_part + second[lane] * part)
}

#[inline(always)]
fn whole<const IS_BGRA: bool>(pixel: &[u8; 4]) -> [u8; 4] {
    let own = pixel[3];
    if IS_BGRA {
        [own.min(pixel[0]), own.min(pixel[1]), own.min(pixel[2]), own]
    } else {
        [own.min(pixel[2]), own.min(pixel[1]), own.min(pixel[0]), own]
    }
}

#[inline(always)]
fn soft(color: [u8; 3], own: u8, slope: [f32; 4], side: impl FnOnce() -> [f32; 6]) -> [u8; 4] {
    let opacity = f32::from(own);
    let mut color = if own == 255 {
        [DIV_255[color[0] as usize], DIV_255[color[1] as usize], DIV_255[color[2] as usize]]
    } else {
        color.map(|value| f32::from(value) / opacity)
    };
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

fn slope(share: &[f32; 8], products: &[f32; 8]) -> [f32; 4] {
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

fn side(color: [f32; 3], sum: &[f32; 8]) -> [f32; 6] {
    let share = sum[6];
    std::array::from_fn(|lane| match lane {
        0..3 if share > 1e-4 => sum[lane] / share,
        3..6 if share < 0.9999 => sum[lane] / (1.0 - share),
        _ => color[lane % 3],
    })
}
