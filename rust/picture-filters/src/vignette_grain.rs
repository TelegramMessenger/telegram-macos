use crate::{
    BYTE_TO_F32, Ink, Rect, ink_to_rgba, rgba_to_ink, swift_max_f32, swift_max_f64, swift_min_f32, swift_min_f64,
    thread_count, valid_rgba_layout,
};

const CACHE_SIZE: usize = 1024;
const CACHE_MASK: usize = CACHE_SIZE - 1;

#[derive(Clone, Debug)]
struct GrainState {
    cell: [f32; 2],
    bottom_left: [f32; 2],
    bottom_right: [f32; 2],
    top_left: [f32; 2],
    top_right: [f32; 2],
    known_point: [[f32; 2]; CACHE_SIZE],
    known_gradient: [[f32; 2]; CACHE_SIZE],
}

impl GrainState {
    fn new() -> Self {
        Self {
            cell: [f32::INFINITY; 2],
            bottom_left: [0.0; 2],
            bottom_right: [0.0; 2],
            top_left: [0.0; 2],
            top_right: [0.0; 2],
            known_point: [[f32::NAN; 2]; CACHE_SIZE],
            known_gradient: [[0.0; 2]; CACHE_SIZE],
        }
    }

    #[inline(always)]
    fn hash(x: f32, y: f32) -> f32 {
        (x * 12.9898_f32 + y * 78.233_f32).sin() * 43758.5453_f32
    }

    #[inline(always)]
    fn gradient(&mut self, point: [f32; 2]) -> [f32; 2] {
        let slot = if point[0].abs() + point[1].abs() < 16_777_216.0 {
            (((point[1] as i32) << 2) | ((point[0] as i32) & 3)) as usize & CACHE_MASK
        } else {
            0
        };
        if self.known_point[slot] == point {
            return self.known_gradient[slot];
        }
        let lx = (point[0] + 0.5) / 256.0;
        let ly = (point[1] + 0.5) / 256.0;
        let value = Self::hash(lx, ly) * 1.3647_f32;
        let permutation = (value - value.floor()) * 2.0 - 1.0;
        let seed = Self::hash(permutation, 0.5_f32 / 256.0_f32);
        let p0 = seed;
        let p1 = seed * 1.2154_f32;
        let gradient = [(p0 - p0.floor()) * 8.0 - 5.0, (p1 - p1.floor()) * 8.0 - 5.0];
        self.known_point[slot] = point;
        self.known_gradient[slot] = gradient;
        gradient
    }

    #[inline(always)]
    fn noise(&mut self, px: f32, py: f32) -> f32 {
        let nx = px.floor();
        let ny = py.floor();
        if nx != self.cell[0] || ny != self.cell[1] {
            if nx == self.cell[0] && ny == self.cell[1] + 1.0 {
                self.bottom_left = self.top_left;
                self.bottom_right = self.top_right;
            } else {
                self.bottom_left = self.gradient([nx, ny]);
                self.bottom_right = self.gradient([nx + 1.0, ny]);
            }
            self.top_left = self.gradient([nx, ny + 1.0]);
            self.top_right = self.gradient([nx + 1.0, ny + 1.0]);
            self.cell = [nx, ny];
        }
        let fx = px - nx;
        let fy = py - ny;
        let bx = ((fx * fx) * fx) * (fx * (fx * 6.0 - 15.0) + 10.0);
        let by = ((fy * fy) * fy) * (fy * (fy * 6.0 - 15.0) + 10.0);
        let row = |left: [f32; 2], right: [f32; 2], y: f32| -> f32 {
            let a = left[0] * fx + left[1] * y;
            let b = right[0] * (fx - 1.0) + right[1] * y;
            a + (b - a) * bx
        };
        let lower = row(self.bottom_left, self.bottom_right, fy);
        lower + (row(self.top_left, self.top_right, fy - 1.0) - lower) * by
    }
}

#[derive(Clone, Copy, Debug)]
struct VignetteParams {
    bounds: Rect,
    size_x: f32,
    size_y: f32,
    vignette: f32,
    grain: f32,
    sine: f32,
    cosine: f32,
    inv_sqrt_half: f32,
}

impl VignetteParams {
    #[inline(always)]
    fn apply_uv(&self, state: &mut GrainState, mut color: [f32; 3], u: f32, v: f32) -> [f32; 3] {
        if self.vignette != 0.0 {
            let distance = ((u * u + v * v).sqrt() / self.inv_sqrt_half) * 0.7;
            let power = 1.0_f32 / (1.0_f32 - 0.62_f32);
            let curve = if distance > 0.5 {
                1.0 - (2.0 - 2.0 * distance).powf(power) * 0.5
            } else {
                (2.0 * distance).powf(power) * 0.5
            };
            let amount = (curve * self.vignette.abs()) * 0.645;
            let exponent = 1.0 / (1.0 - amount);
            let scale = 1.0 - amount * amount;
            let neg = self.vignette < 0.0;
            for c in &mut color {
                let tone = if neg { 1.0 - *c } else { *c };
                let shaded = swift_min_f32(1.0, swift_max_f32(0.0, tone)).powf(exponent) * scale;
                *c = if neg { 1.0 - shaded } else { shaded };
            }
        }
        if self.grain > 0.0 {
            let luminance =
                swift_min_f32(1.0, swift_max_f32(0.0, (color[0] * 0.299 + color[1] * 0.587) + color[2] * 0.114));
            let t = swift_min_f32(1.0, luminance / 0.2);
            let base = swift_min_f32(1.0, swift_max_f32(0.0, (1.0 - (t * t) * (3.0 - 2.0 * t)) + luminance));
            let weight = 1.0 - ((base * base) * base) * base;
            if weight > 0.0 {
                let rx = u * self.cosine - v * self.sine;
                let ry = u * self.sine + v * self.cosine;
                let noise = state.noise(((rx + 0.5) * self.size_x) / 2.3, ((ry + 0.5) * self.size_y) / 2.3);
                let delta = ((noise * weight) * self.grain) * 0.04;
                color[0] += delta;
                color[1] += delta;
                color[2] += delta;
            }
        }
        [
            swift_min_f32(1.0, swift_max_f32(0.0, color[0])),
            swift_min_f32(1.0, swift_max_f32(0.0, color[1])),
            swift_min_f32(1.0, swift_max_f32(0.0, color[2])),
        ]
    }

    #[inline(always)]
    fn apply_with_state(&self, state: &mut GrainState, pixel: Ink, x: f64, y: f64) -> Ink {
        let w = pixel[3];
        if !(w > 0.0) || !self.bounds.covers(x, y) {
            return [0.0; 4];
        }
        let u = ((x - self.bounds.x) as f32) / self.size_x - 0.5;
        let v = (1.0 - ((y - self.bounds.y) as f32) / self.size_y) - 0.5;
        let out = self.apply_uv(state, [pixel[0] / w, pixel[1] / w, pixel[2] / w], u, v);
        [out[0] * w, out[1] * w, out[2] * w, w]
    }
}

#[derive(Clone, Debug)]
pub struct VignetteAndGrain {
    params: VignetteParams,
    state: GrainState,
}

impl VignetteAndGrain {
    pub fn new(extent: Rect, vignette: f64, grain: f64) -> Option<Self> {
        let bounds = extent.normalized();
        let size_x = bounds.width as f32;
        let size_y = bounds.height as f32;
        if !(size_x > 0.0)
            || !(size_y > 0.0)
            || !size_x.is_finite()
            || !size_y.is_finite()
            || !bounds.x.is_finite()
            || !bounds.y.is_finite()
            || !bounds.max_x().is_finite()
            || !bounds.max_y().is_finite()
        {
            return None;
        }
        let vignette = swift_max_f64(-1.0, swift_min_f64(1.0, vignette)) as f32;
        let grain = swift_max_f64(0.0, swift_min_f64(1.0, grain)) as f32;
        Some(Self {
            params: VignetteParams {
                bounds,
                size_x,
                size_y,
                vignette,
                grain,
                sine: 1.425_f32.sin(),
                cosine: 1.425_f32.cos(),
                inv_sqrt_half: 0.5_f32.sqrt(),
            },
            state: GrainState::new(),
        })
    }

    #[inline(always)]
    pub fn apply(&mut self, pixel: Ink, x: f64, y: f64) -> Ink {
        self.params.apply_with_state(&mut self.state, pixel, x, y)
    }

    pub fn apply_row(&mut self, line: &mut [Ink], first_x: f64, y: f64) {
        let params = self.params;
        for (i, pixel) in line.iter_mut().enumerate() {
            *pixel = params.apply_with_state(&mut self.state, *pixel, (first_x + i as f64) + 0.5, y);
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let params = self.params;
        let max_y = params.bounds.y + height as f64;
        let u_vals: Vec<(f32, bool)> = (0..width)
            .map(|col| {
                let x = (params.bounds.x + col as f64) + 0.5;
                let u = ((x - params.bounds.x) as f32) / params.size_x - 0.5;
                (u, x >= params.bounds.x && x < params.bounds.max_x())
            })
            .collect();
        let u_ref = &u_vals;
        let strip_width = if params.grain > 0.0 { 256usize } else { width };
        let threads = thread_count(width * height, height);
        let rows = &mut pixels[..height * row_bytes];
        let process_chunk = |start_row: usize, chunk: &mut [u8]| {
            let mut state = GrainState::new();
            let chunk_rows = chunk.len() / row_bytes;
            let mut strip = 0usize;
            while strip < width {
                let strip_end = (strip + strip_width).min(width);
                for offset in 0..chunk_rows {
                    let row = start_row + offset;
                    let y = (max_y - row as f64) - 0.5;
                    let y_ok = y >= params.bounds.y && y < params.bounds.max_y();
                    let v = (1.0 - ((y - params.bounds.y) as f32) / params.size_y) - 0.5;
                    let row_slice = &mut chunk[offset * row_bytes + strip * 4..offset * row_bytes + strip_end * 4];
                    if !y_ok {
                        row_slice.fill(0);
                        continue;
                    }
                    for (dx, px) in row_slice.chunks_exact_mut(4).enumerate() {
                        let (u, x_ok) = u_ref[strip + dx];
                        let a = px[3];
                        if !x_ok || a == 0 {
                            px[0] = 0;
                            px[1] = 0;
                            px[2] = 0;
                            px[3] = 0;
                        } else if a == 255 {
                            let out = params.apply_uv(
                                &mut state,
                                [BYTE_TO_F32[px[0] as usize], BYTE_TO_F32[px[1] as usize], BYTE_TO_F32[px[2] as usize]],
                                u,
                                v,
                            );
                            px[0] = (out[0] * 255.0).round() as u8;
                            px[1] = (out[1] * 255.0).round() as u8;
                            px[2] = (out[2] * 255.0).round() as u8;
                        } else {
                            let ink = rgba_to_ink(px[0], px[1], px[2], a);
                            let w = ink[3];
                            let out = params.apply_uv(&mut state, [ink[0] / w, ink[1] / w, ink[2] / w], u, v);
                            px.copy_from_slice(&ink_to_rgba([out[0] * w, out[1] * w, out[2] * w, w]));
                        }
                    }
                }
                strip = strip_end;
            }
        };
        if threads <= 1 {
            process_chunk(0, rows);
        } else {
            let chunk_rows = height.div_ceil(threads);
            let chunk_bytes = chunk_rows * row_bytes;
            std::thread::scope(|scope| {
                for (index, chunk) in rows.chunks_mut(chunk_bytes).enumerate() {
                    let start_row = index * chunk_rows;
                    scope.spawn(move || process_chunk(start_row, chunk));
                }
            });
        }
        true
    }
}
