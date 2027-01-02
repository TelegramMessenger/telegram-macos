use std::sync::LazyLock;

use crate::power::Power;
use crate::{
    BYTE_TO_F32, Ink, Rect, byte, ink_to_rgba, rgba_to_ink, swift_max_f32, swift_max_f64, swift_min_f32, swift_min_f64,
    thread_count, valid_rgba_layout,
};

const CACHE_SIZE: usize = 1024;
const CACHE_MASK: usize = CACHE_SIZE - 1;
const LANES: usize = 8;
const UNSURE: f32 = 0.001;
const VIGNETTE_POWER: f32 = 1.0_f32 / (1.0_f32 - 0.62_f32);

static VIGNETTE_CURVE: LazyLock<Power> = LazyLock::new(|| Power::new(VIGNETTE_POWER));
static LOG2_BYTE: LazyLock<[f32; 256]> = LazyLock::new(|| {
    std::array::from_fn(|i| if i == 0 { -1000.0 } else { f64::from(BYTE_TO_F32[i]).log2() as f32 })
});

#[inline(always)]
fn exp2_near(asked: f32) -> f32 {
    let low = if asked < 125.0 { asked } else { 125.0 };
    let clamped = if low > -126.0 { low } else { -126.0 };
    let shifted = clamped + 12_582_912.0;
    let nearest = shifted.to_bits().wrapping_sub(12_582_912.0_f32.to_bits()) as i32;
    let r = (clamped - (shifted - 12_582_912.0)) * std::f32::consts::LN_2;
    let tail = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r * (1.0 / 720.0))))));
    let found = tail * f32::from_bits(((nearest + 127) as u32) << 23);
    if asked <= -126.0 { 0.0 } else { found }
}

#[derive(Clone, Debug)]
struct GrainState {
    cell: [f32; 2],
    bottom_left: [f32; 2],
    bottom_right: [f32; 2],
    top_left: [f32; 2],
    top_right: [f32; 2],
    gradients: Box<[([f32; 2], [f32; 2])]>,
}

impl GrainState {
    fn new() -> Self {
        Self {
            cell: [f32::INFINITY; 2],
            bottom_left: [0.0; 2],
            bottom_right: [0.0; 2],
            top_left: [0.0; 2],
            top_right: [0.0; 2],
            gradients: vec![([f32::NAN; 2], [0.0; 2]); CACHE_SIZE].into_boxed_slice(),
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
        let cached = &mut self.gradients[slot];
        if cached.0 == point {
            return cached.1;
        }
        let lx = (point[0] + 0.5) / 256.0;
        let ly = (point[1] + 0.5) / 256.0;
        let value = Self::hash(lx, ly) * 1.3647_f32;
        let permutation = (value - value.floor()) * 2.0 - 1.0;
        let seed = Self::hash(permutation, 0.5_f32 / 256.0_f32);
        let p0 = seed;
        let p1 = seed * 1.2154_f32;
        let gradient = [(p0 - p0.floor()) * 8.0 - 5.0, (p1 - p1.floor()) * 8.0 - 5.0];
        *cached = (point, gradient);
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
    fn grain_delta(&self, state: &mut GrainState, color: [f32; 3], u: f32, v: f32) -> f32 {
        let luminance =
            swift_min_f32(1.0, swift_max_f32(0.0, (color[0] * 0.299 + color[1] * 0.587) + color[2] * 0.114));
        let t = swift_min_f32(1.0, luminance / 0.2);
        let base = swift_min_f32(1.0, swift_max_f32(0.0, (1.0 - (t * t) * (3.0 - 2.0 * t)) + luminance));
        let weight = 1.0 - ((base * base) * base) * base;
        if weight > 0.0 {
            let rx = u * self.cosine - v * self.sine;
            let ry = u * self.sine + v * self.cosine;
            let noise = state.noise(((rx + 0.5) * self.size_x) / 2.3, ((ry + 0.5) * self.size_y) / 2.3);
            ((noise * weight) * self.grain) * 0.04
        } else {
            0.0
        }
    }

    #[inline(always)]
    fn apply_uv(&self, state: &mut GrainState, mut color: [f32; 3], u: f32, v: f32) -> [f32; 3] {
        if self.vignette != 0.0 {
            let distance = ((u * u + v * v).sqrt() / self.inv_sqrt_half) * 0.7;
            let curve = if distance > 0.5 {
                1.0 - (2.0 - 2.0 * distance).powf(VIGNETTE_POWER) * 0.5
            } else {
                (2.0 * distance).powf(VIGNETTE_POWER) * 0.5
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
            let delta = self.grain_delta(state, color, u, v);
            color[0] += delta;
            color[1] += delta;
            color[2] += delta;
        }
        [
            swift_min_f32(1.0, swift_max_f32(0.0, color[0])),
            swift_min_f32(1.0, swift_max_f32(0.0, color[1])),
            swift_min_f32(1.0, swift_max_f32(0.0, color[2])),
        ]
    }

    #[inline(always)]
    fn apply_pixel(&self, state: &mut GrainState, px: &mut [u8], u: f32, x_ok: bool, v: f32) {
        let a = px[3];
        if !x_ok || a == 0 {
            px[0] = 0;
            px[1] = 0;
            px[2] = 0;
            px[3] = 0;
        } else if a == 255 {
            let out = self.apply_uv(
                state,
                [BYTE_TO_F32[px[0] as usize], BYTE_TO_F32[px[1] as usize], BYTE_TO_F32[px[2] as usize]],
                u,
                v,
            );
            px[0] = byte(out[0] * 255.0);
            px[1] = byte(out[1] * 255.0);
            px[2] = byte(out[2] * 255.0);
        } else {
            let ink = rgba_to_ink(px[0], px[1], px[2], a);
            let w = ink[3];
            let out = self.apply_uv(state, [ink[0] / w, ink[1] / w, ink[2] / w], u, v);
            px.copy_from_slice(&ink_to_rgba([out[0] * w, out[1] * w, out[2] * w, w]));
        }
    }

    fn apply_vignette_block(
        &self,
        curve_power: &Power,
        log2_byte: &[f32; 256],
        state: &mut GrainState,
        block: &mut [u8],
        us: &[(f32, bool)],
        v: f32,
    ) {
        let v_sq = v * v;
        let vig_abs = self.vignette.abs();
        let neg = self.vignette < 0.0;
        let has_grain = self.grain > 0.0;
        let (mut outer, mut bases) = ([false; LANES], [0.0_f32; LANES]);
        for lane in 0..LANES {
            let u = us[lane].0;
            let distance = ((u * u + v_sq).sqrt() / self.inv_sqrt_half) * 0.7;
            outer[lane] = distance > 0.5;
            bases[lane] = if outer[lane] { 2.0 - 2.0 * distance } else { 2.0 * distance };
        }
        let halves = curve_power.raise(&bases);
        let (mut exponents, mut scales) = ([0.0_f32; LANES], [0.0_f32; LANES]);
        let mut unsure = [0_u32; LANES];
        for lane in 0..LANES {
            let curve = if outer[lane] { 1.0 - halves[lane] * 0.5 } else { halves[lane] * 0.5 };
            let amount = (curve * vig_abs) * 0.645;
            exponents[lane] = 1.0 / (1.0 - amount);
            scales[lane] = 1.0 - amount * amount;
            unsure[lane] = u32::from(!(amount >= 0.0 && amount <= 0.645));
        }
        let mut colors = [[0.0_f32; LANES]; 3];
        let pixels = block.as_chunks_mut::<4>().0;
        for ch in 0..3 {
            let mut logs = [0.0_f32; LANES];
            for lane in 0..LANES {
                let raw = pixels[lane][ch] as usize;
                logs[lane] = log2_byte[if neg { 255 - raw } else { raw }];
            }
            for lane in 0..LANES {
                let shaded = exp2_near(logs[lane] * exponents[lane]) * scales[lane];
                colors[ch][lane] = if neg { 1.0 - shaded } else { shaded };
            }
        }
        if has_grain {
            for lane in 0..LANES {
                let delta = self.grain_delta(state, [colors[0][lane], colors[1][lane], colors[2][lane]], us[lane].0, v);
                colors[0][lane] += delta;
                colors[1][lane] += delta;
                colors[2][lane] += delta;
            }
        }
        let mut bytes = [[0_u8; LANES]; 3];
        for ch in 0..3 {
            for lane in 0..LANES {
                let held = swift_min_f32(1.0, swift_max_f32(0.0, colors[ch][lane])) * 255.0;
                let raised = held + 0.5;
                let whole = raised as i32;
                let part = raised - whole as f32;
                unsure[lane] |= u32::from(part < UNSURE) | u32::from(part > 1.0 - UNSURE);
                bytes[ch][lane] = whole as u8;
            }
        }
        for (lane, px) in pixels.iter_mut().enumerate() {
            if unsure[lane] == 0 {
                px[0] = bytes[0][lane];
                px[1] = bytes[1][lane];
                px[2] = bytes[2][lane];
            } else {
                self.apply_pixel(state, px, us[lane].0, true, v);
            }
        }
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
        let curve_power_ref = (params.vignette != 0.0).then(|| &*VIGNETTE_CURVE);
        let log2_byte_ref = (params.vignette != 0.0).then(|| &*LOG2_BYTE);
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
                    let mut dx = 0usize;
                    if let (Some(curve_power), Some(log2_byte)) = (curve_power_ref, log2_byte_ref) {
                        let (blocks, _) = row_slice.as_chunks_mut::<{ LANES * 4 }>();
                        for block in blocks {
                            let us = &u_ref[strip + dx..strip + dx + LANES];
                            let fast = block
                                .chunks_exact(4)
                                .zip(us)
                                .fold(true, |ok, (px, &(_, x_ok))| ok & x_ok & (px[3] == 255));
                            if fast {
                                params.apply_vignette_block(curve_power, log2_byte, &mut state, block, us, v);
                            } else {
                                for (px, &(u, x_ok)) in block.chunks_exact_mut(4).zip(us) {
                                    params.apply_pixel(&mut state, px, u, x_ok, v);
                                }
                            }
                            dx += LANES;
                        }
                    }
                    for (px, &(u, x_ok)) in row_slice[dx * 4..].chunks_exact_mut(4).zip(&u_ref[strip + dx..strip_end]) {
                        params.apply_pixel(&mut state, px, u, x_ok, v);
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fast_vignette_rgba_matches_pixel_by_pixel_exactly() {
        let mut seed = 0x9e37_79b9_7f4a_7c15_u64;
        let mut next_u8 = || -> u8 {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            (seed >> 24) as u8
        };
        let cases = [
            (1, 1, 4, Rect::new(0.0, 0.0, 1.0, 1.0), 1.0, 0.0),
            (8, 3, 36, Rect::new(0.0, 0.0, 8.0, 3.0), -1.0, 0.0),
            (17, 13, 72, Rect::new(-4.0, 7.0, 17.0, 13.0), 0.7, 0.0),
            (33, 21, 140, Rect::new(0.0, 0.0, 33.0, 21.0), 0.73, 0.65),
            (33, 21, 140, Rect::new(0.0, 0.0, 33.0, 21.0), -0.82, 0.45),
            (33, 21, 140, Rect::new(0.0, 0.0, 33.0, 21.0), 0.99, 1.0),
            (33, 21, 140, Rect::new(0.0, 0.0, 33.0, 21.0), -0.99, 1.0),
            (25, 9, 100, Rect::new(5.0, 2.0, 14.0, 6.0), 0.9, 0.2),
            (16, 8, 64, Rect::new(0.0, 0.0, 16.0, 8.0), 0.0, 0.8),
        ];
        for (width, height, row_bytes, extent, vignette, grain) in cases {
            let mut src = vec![0_u8; height * row_bytes];
            for row in 0..height {
                for col in 0..width {
                    let i = row * row_bytes + col * 4;
                    src[i] = next_u8();
                    src[i + 1] = next_u8();
                    src[i + 2] = next_u8();
                    src[i + 3] = match (row * width + col) % 11 {
                        0 => 0,
                        1 => 127,
                        _ => 255,
                    };
                }
            }
            let filter = VignetteAndGrain::new(extent, vignette, grain).unwrap();
            let mut got = src.clone();
            assert!(filter.apply_rgba(&mut got, width, height, row_bytes));
            let mut want = src;
            let mut state = GrainState::new();
            let max_y = filter.params.bounds.y + height as f64;
            for row in 0..height {
                let y = (max_y - row as f64) - 0.5;
                for col in 0..width {
                    let x = (filter.params.bounds.x + col as f64) + 0.5;
                    let i = row * row_bytes + col * 4;
                    let px = &mut want[i..i + 4];
                    let out = filter.params.apply_with_state(
                        &mut state,
                        rgba_to_ink(px[0], px[1], px[2], px[3]),
                        x,
                        y,
                    );
                    px.copy_from_slice(&ink_to_rgba(out));
                }
            }
            assert_eq!(got, want, "mismatch for {width}x{height} v={vignette} g={grain}");
        }
        for amount_step in 0..=645_u32 {
            let amount = amount_step as f32 / 1000.0;
            let exponent = 1.0 / (1.0 - amount);
            let scale = 1.0 - amount * amount;
            for byte_val in 0..=255_u8 {
                let tone = BYTE_TO_F32[byte_val as usize];
                let exact = tone.powf(exponent) * scale * 255.0;
                let approx = exp2_near(LOG2_BYTE[byte_val as usize] * exponent) * scale * 255.0;
                assert!(
                    (exact - approx).abs() < UNSURE,
                    "err={} at amount={amount} byte={byte_val}",
                    (exact - approx).abs()
                );
            }
        }
    }
}
