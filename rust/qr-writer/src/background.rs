use std::sync::Mutex;
use std::thread;

#[inline]
fn weights(t: f64) -> [f64; 3] {
    let t = t.clamp(0., 1.) * 2.;
    let u = if t >= 1. { t - 1. } else { t };
    let u2 = u * u;
    let u3 = u2 * u;
    let a = 2. * u3 - 3. * u2 + 1.;
    let b = u3 - 2. * u2 + u;
    let c = -2. * u3 + 3. * u2;
    let d = u3 - u2;
    if t >= 1. { [-b * 0.5, a - d, b * 0.5 + c + d] } else { [a - b - d * 0.5, b + c, d * 0.5] }
}

#[inline]
fn surface<const N: usize>(values: &[[f64; N]; 9], u: [f64; 3], v: [f64; 3]) -> [f64; N] {
    std::array::from_fn(|i| {
        let row = |r: usize| values[r][i] * u[0] + values[r + 1][i] * u[1] + values[r + 2][i] * u[2];
        row(0) * v[0] + row(3) * v[1] + row(6) * v[2]
    })
}

fn inverse(points: &[[f64; 2]; 9], x: f64, y: f64) -> [f64; 2] {
    let (mut s, mut t) = (x, y);
    for _ in 0..8 {
        let (u, v) = (weights(s), weights(t));
        let [px, py] = surface(points, u, v);
        let (ex, ey) = (px - x, py - y);
        if ex.abs() < 1e-5 && ey.abs() < 1e-5 {
            break;
        }
        let s0 = (s - 1e-4).max(0.);
        let s1 = (s + 1e-4).min(1.);
        let t0 = (t - 1e-4).max(0.);
        let t1 = (t + 1e-4).min(1.);
        let p = surface(points, weights(s1), v);
        let q = surface(points, weights(s0), v);
        let dsx = (p[0] - q[0]) / (s1 - s0);
        let dsy = (p[1] - q[1]) / (s1 - s0);
        let p = surface(points, u, weights(t1));
        let q = surface(points, u, weights(t0));
        let dtx = (p[0] - q[0]) / (t1 - t0);
        let dty = (p[1] - q[1]) / (t1 - t0);
        let det = dsx * dty - dtx * dsy;
        if det.abs() <= 1e-9 {
            break;
        }
        s = (s - (dty * ex - dtx * ey) / det).clamp(0., 1.);
        t = (t - (-dsy * ex + dsx * ey) / det).clamp(0., 1.);
    }
    [s, t]
}

fn bgra([light, a, b]: [f64; 3]) -> [u8; 4] {
    fn gamma(c: f64) -> u8 {
        let x = c.clamp(0., 1.);
        let g = if x <= 0.0031308 { 12.92 * x } else { 1.055 * x.powf(1. / 2.4) - 0.055 };
        (g * 255.) as u8
    }
    let l = (light + 0.3963377774 * a + 0.2158037573 * b).powf(3.);
    let m = (light - 0.1055613458 * a - 0.0638541728 * b).powf(3.);
    let s = (light - 0.0894841775 * a - 1.2914855480 * b).powf(3.);
    [
        gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
        gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
        gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
        255,
    ]
}

const WIDTH: usize = 79;
const STRIDE: usize = WIDTH * 4;

fn axis(i: usize, size: usize, steps: usize) -> (usize, f64) {
    let u = (-0.12 + (i as f64 + 0.5) / size as f64 * 1.24).clamp(0., 1.) * (steps - 1) as f64;
    let j = (u as usize).min(steps - 2);
    (j, u - j as f64)
}

pub fn mesh_background(colors: &[[f64; 3]; 9], points: &[[f64; 2]; 9], height: usize) -> Option<Vec<u8>> {
    if !(2..=320).contains(&height)
        || !points.iter().flatten().all(|p| (0.0..=1.0).contains(p))
        || !colors.iter().flatten().all(|v| v.is_finite())
    {
        return None;
    }
    let rows = (17 * height).div_ceil(WIDTH).clamp(17, 48);
    let mut grid = vec![[0.; 2]; rows * 17];
    let mut used = [false; 48];
    for y in 0..height {
        let (j, _) = axis(y, height, rows);
        used[j] = true;
        used[j + 1] = true;
    }
    for (j, row) in grid.as_chunks_mut::<17>().0.iter_mut().enumerate() {
        if used[j] {
            for (i, st) in row.iter_mut().enumerate() {
                *st = inverse(points, i as f64 / 16., j as f64 / (rows - 1) as f64);
            }
        }
    }
    let columns: [_; WIDTH] = std::array::from_fn(|i| axis(i, WIDTH, 17));
    let margin = |n| (0..n).take_while(|&i| axis(i, n, 17) == (0, 0.)).count().saturating_sub(1);
    let left = margin(WIDTH);
    let top = margin(height);
    let render = |first: usize, part: &mut [u8]| {
        for (dy, line) in part.as_chunks_mut::<STRIDE>().0.iter_mut().enumerate() {
            let (j, fy) = axis(first + dy, height, rows);
            let pixels = line.as_chunks_mut::<4>().0;
            for x in left..WIDTH - left {
                let (i, fx) = columns[x];
                let sample = |k: usize| {
                    let row = |y: usize| {
                        let a = grid[y * 17 + i][k];
                        a + (grid[y * 17 + i + 1][k] - a) * fx
                    };
                    let top = row(j);
                    top + (row(j + 1) - top) * fy
                };
                pixels[x] = bgra(surface(colors, weights(sample(0)), weights(sample(1))));
            }
            let (a, b) = (pixels[left], pixels[WIDTH - left - 1]);
            pixels[..left].fill(a);
            pixels[WIDTH - left..].fill(b);
        }
    };
    let mut out = vec![0; height * STRIDE];
    let end = height - top;
    let inner = &mut out[top * STRIDE..end * STRIDE];
    let workers = if height <= 48 {
        1
    } else {
        thread::available_parallelism().map_or(1, usize::from).min(4).min(height.div_ceil(48))
    };
    if workers == 1 {
        render(top, inner);
    } else {
        let step = (end - top).div_ceil(workers);
        let parts = Mutex::new(inner.chunks_mut(step * STRIDE).enumerate());
        let work = || {
            while let Some((i, part)) = parts.lock().ok().and_then(|mut parts| parts.next()) {
                render(top + i * step, part);
            }
        };
        thread::scope(|scope| {
            for _ in 1..workers {
                if thread::Builder::new().spawn_scoped(scope, work).is_err() {
                    break;
                }
            }
            work();
        });
    }
    for y in 0..top {
        out.copy_within(top * STRIDE..(top + 1) * STRIDE, y * STRIDE);
        out.copy_within((end - 1) * STRIDE..end * STRIDE, (end + y) * STRIDE);
    }
    Some(out)
}
