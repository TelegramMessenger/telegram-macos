use crate::parts::share;
use crate::{
    BYTE_TO_F32, Ink, colored, ink_to_rgba, rgba_to_ink, swift_max_f32, swift_max_f64, swift_min_f32, swift_min_f64,
    thread_count, thread_count_with, valid_rgba_layout,
};

#[inline(always)]
fn add4(a: Ink, b: Ink) -> Ink {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2], a[3] + b[3]]
}

#[inline(always)]
fn sub4(a: Ink, b: Ink) -> Ink {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2], a[3] - b[3]]
}

#[inline(always)]
fn scale4(a: Ink, s: f32) -> Ink {
    [a[0] * s, a[1] * s, a[2] * s, a[3] * s]
}

#[derive(Clone, Debug)]
pub struct ColorCube {
    colors: Vec<Ink>,
    dimension: usize,
}

impl ColorCube {
    pub fn new(data: &[u8], dimension: usize) -> Option<Self> {
        if !(2..=128).contains(&dimension) {
            return None;
        }
        let entries_count = dimension * dimension * dimension;
        if data.len() != entries_count * 16 {
            return None;
        }
        let mut colors = Vec::with_capacity(entries_count);
        for chunk in data.chunks_exact(16) {
            let r = f32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]);
            let g = f32::from_le_bytes([chunk[4], chunk[5], chunk[6], chunk[7]]);
            let b = f32::from_le_bytes([chunk[8], chunk[9], chunk[10], chunk[11]]);
            let a = f32::from_le_bytes([chunk[12], chunk[13], chunk[14], chunk[15]]);
            if !(0.0..=1.0).contains(&a)
                || !(0.0..=a).contains(&r)
                || !(0.0..=a).contains(&g)
                || !(0.0..=a).contains(&b)
            {
                return None;
            }
            colors.push([r, g, b, a]);
        }
        Some(Self { colors, dimension })
    }

    pub fn dimension(&self) -> usize {
        self.dimension
    }

    pub fn colors(&self) -> &[Ink] {
        &self.colors
    }

    #[inline(always)]
    pub fn lookup(&self, pixel: Ink) -> Ink {
        let dim = self.dimension;
        let scale = (dim - 1) as f32;
        let red = swift_min_f32(1.0, swift_max_f32(0.0, pixel[0])) * scale;
        let green = swift_min_f32(1.0, swift_max_f32(0.0, pixel[1])) * scale;
        let blue = swift_min_f32(1.0, swift_max_f32(0.0, pixel[2])) * scale;
        let max_cell = dim - 2;
        let r = (red as usize).min(max_cell);
        let g = (green as usize).min(max_cell);
        let b = (blue as usize).min(max_cell);
        let x = red - r as f32;
        let y = green - g as f32;
        let z = blue - b as f32;
        let index = (b * dim + g) * dim + r;
        let next_row = index + dim;
        let plane = index + dim * dim;
        let c000 = self.colors[index];
        let c100 = self.colors[index + 1];
        let c010 = self.colors[next_row];
        let c110 = self.colors[next_row + 1];
        let c001 = self.colors[plane];
        let c101 = self.colors[plane + 1];
        let c011 = self.colors[plane + dim];
        let c111 = self.colors[plane + dim + 1];
        let first = add4(c000, scale4(sub4(c100, c000), x));
        let middle = add4(first, scale4(sub4(add4(c010, scale4(sub4(c110, c010), x)), first), y));
        let low = add4(c001, scale4(sub4(c101, c001), x));
        let high = add4(low, scale4(sub4(add4(c011, scale4(sub4(c111, c011), x)), low), y));
        add4(middle, scale4(sub4(high, middle), z))
    }

    pub fn apply_row(&self, line: &mut [Ink]) {
        for pixel in line.iter_mut() {
            *pixel = colored(*pixel, |c| self.lookup(c));
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let threads = thread_count(width * height, height);
        let rows = &mut pixels[..height * row_bytes];
        let run = |chunk: &mut [u8]| {
            for row in chunk.chunks_exact_mut(row_bytes) {
                for px in row[..width * 4].chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        let out = self.lookup([
                            BYTE_TO_F32[px[0] as usize],
                            BYTE_TO_F32[px[1] as usize],
                            BYTE_TO_F32[px[2] as usize],
                            1.0,
                        ]);
                        px.copy_from_slice(&ink_to_rgba(out));
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        px.copy_from_slice(&ink_to_rgba(colored(ink, |c| self.lookup(c))));
                    }
                }
            }
        };
        if threads <= 1 {
            run(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            share(rows.chunks_mut(chunk_bytes), run);
        }
        true
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Curve {
    segments: [Ink; 4],
}

impl Curve {
    pub fn new(a: f32, b: f32, c: f32, d: f32, e: f32) -> Self {
        let left = (a - 2.0 * b) + c;
        let middle = (b - 2.0 * c) + d;
        let right = (c - 2.0 * d) + e;
        let centre = ((4.0 * middle - left) - right) / 14.0;
        let first = (left - centre) / 4.0;
        let last = (right - centre) / 4.0;
        Self { segments: [[a, b, 0.0, first], [b, c, first, centre], [c, d, centre, last], [d, e, last, 0.0]] }
    }

    #[inline(always)]
    pub fn value(&self, input: f32) -> f32 {
        let x = swift_min_f32(1.0, swift_max_f32(0.0, input)) * 4.0;
        let index = (x as usize).min(3);
        let p = self.segments[index];
        let t = x - index as f32;
        let u = 1.0 - t;
        u * (p[0] + (u * u - 1.0) * p[2]) + t * (p[1] + (t * t - 1.0) * p[3])
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let mut lut = [0u8; 256];
        for (i, slot) in lut.iter_mut().enumerate() {
            let v = swift_min_f32(1.0, swift_max_f32(0.0, self.value(i as f32 / 255.0)));
            *slot = (v * 255.0).round() as u8;
        }
        let threads = thread_count_with(width * height, height, 1 << 19);
        let rows = &mut pixels[..height * row_bytes];
        let run = |chunk: &mut [u8]| {
            for row in chunk.chunks_exact_mut(row_bytes) {
                for px in row[..width * 4].chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        px[0] = lut[px[0] as usize];
                        px[1] = lut[px[1] as usize];
                        px[2] = lut[px[2] as usize];
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        let out = colored(ink, |c| [self.value(c[0]), self.value(c[1]), self.value(c[2]), 1.0]);
                        px.copy_from_slice(&ink_to_rgba(out));
                    }
                }
            }
        };
        if threads <= 1 {
            run(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            share(rows.chunks_mut(chunk_bytes), run);
        }
        true
    }
}

#[derive(Clone, Debug)]
pub struct HighlightsAndShadows {
    contrast: f32,
    darken: bool,
    saturation: [f32; 3],
    response: [Ink; 257],
}

impl HighlightsAndShadows {
    pub fn new(highlights: f64, shadows: f64) -> Option<Self> {
        if !highlights.is_finite() || !shadows.is_finite() {
            return None;
        }
        let light = swift_min_f64(1.0, swift_max_f64(0.0, highlights)) as f32;
        let shade = swift_min_f64(1.0, swift_max_f64(-1.0, shadows)) as f32;
        Some(Self::from_clamped(light, shade))
    }

    fn sample(position: f32, values: &[f32; 9]) -> f32 {
        let x = position * 8.0;
        let i = (x as usize).min(7);
        values[i] + (values[i + 1] - values[i]) * (x - i as f32)
    }

    fn from_clamped(highlights: f32, shadows: f32) -> Self {
        let lift = swift_max_f32(0.0, shadows);
        let darken = shadows < 0.0;
        let contrast = Self::sample(shadows.abs(), &[0.0, 0.003, 0.018, 0.037, 0.05, 0.0625, 0.075, 0.0875, 0.1]);
        let saturation = [0.17 - 0.115 * lift, 0.083 - 0.027 * lift, 0.026 - 0.026 * lift];
        let black = if darken { 0.0 } else { contrast / 2.0 };
        let dark = Self::sample(lift, &[0.0, 0.008, 0.037, 0.084, 0.117, 0.154, 0.199, 0.233, 0.247]);
        let middle = Self::sample(lift, &[0.0, 0.024, 0.092, 0.179, 0.238, 0.34, 0.457, 0.532, 0.552]);
        let bright = Self::sample(lift, &[0.0, 0.039, 0.138, 0.241, 0.298, 0.397, 0.537, 0.65, 0.683]);
        let shadow = Curve::new(black, dark, middle, bright, bright);
        let blend = 0.27 - 0.09 * lift;
        let gain = Self::sample(highlights, &[0.5712, 0.716, 0.8503, 0.9367, 0.9744, 0.9841, 0.9901, 0.9975, 1.0]);
        let offset = swift_max_f32(0.0, (1.0 - highlights) * (0.07 - 0.1 * highlights));
        let weights = [0.0, 0.0072, 0.0625, 0.1763, 0.3308, 0.4937, 0.6495, 0.8185, 1.0];
        let mut response = [[0.0f32; 4]; 257];
        for (index, slot) in response.iter_mut().enumerate() {
            let x = index as f32 / 256.0;
            let toe = x * 16.0;
            let up = if toe < 1.0 {
                black + ((dark - black) * toe) * (1.0 + (0.45 * lift) * (1.0 - toe))
            } else {
                shadow.value(x.sqrt())
            };
            let down = (offset + x) - gain * x.powf(2.0 - highlights);
            let chroma = blend + (1.0 - blend) * x.powf(0.9 - 0.43 * lift);
            *slot = [(up * (1.0 - x)) * (1.0 - x), Self::sample(x, &weights), down, chroma];
        }
        Self { contrast, darken, saturation, response }
    }

    #[inline(always)]
    fn lookup(&self, value: f32) -> Ink {
        let x = swift_min_f32(1.0, swift_max_f32(0.0, value)) * 256.0;
        let i = (x as usize).min(255);
        let a = self.response[i];
        let b = self.response[i + 1];
        add4(a, scale4(sub4(b, a), x - i as f32))
    }

    #[inline(always)]
    fn lookup_lane(&self, value: f32, lane: usize) -> f32 {
        let x = swift_min_f32(1.0, swift_max_f32(0.0, value)) * 256.0;
        let i = (x as usize).min(255);
        let a = self.response[i][lane];
        let b = self.response[i + 1][lane];
        a + (b - a) * (x - i as f32)
    }

    #[inline(always)]
    pub fn apply(&self, color: Ink, linear: bool) -> Ink {
        let peak = swift_min_f32(1.0, swift_max_f32(swift_max_f32(swift_max_f32(0.0, color[0]), color[1]), color[2]));
        if !(peak > 0.0) {
            return [0.0, 0.0, 0.0, 1.0];
        }
        let weights = self.lookup(peak);
        let rx = swift_min_f32(peak, swift_max_f32(0.0, color[0])) / peak;
        let ry = swift_min_f32(peak, swift_max_f32(0.0, color[1])) / peak;
        let rz = swift_min_f32(peak, swift_max_f32(0.0, color[2])) / peak;
        let bx = (rx - 1.0) * self.saturation[0];
        let by = (ry - 1.0) * self.saturation[1];
        let bz = (rz - 1.0) * self.saturation[2];
        let shift = ((bx + by) + bz) * swift_min_f32(1.0, peak * 32.0);
        let green = swift_max_f32(0.0, (ry - 0.5 * rx) - 0.25 * rz);
        let amount =
            if self.darken { swift_min_f32(self.contrast, 1.7 * peak) * (1.0 - 0.3 * green) } else { self.contrast };
        let channel = |c: f32, ratio: f32| -> f32 {
            if linear && c < 0.0 {
                return c;
            }
            let base = c - self.lookup_lane(c, 2) * weights[1];
            let lift = weights[0] * (self.lookup_lane(ratio, 3) + shift);
            let result = swift_max_f32(0.0, (base + amount * (base - 0.5)) + lift);
            if linear && result.is_finite() { result } else { swift_min_f32(1.0, result) }
        };
        [channel(color[0], rx), channel(color[1], ry), channel(color[2], rz), 1.0]
    }

    pub fn apply_row(&self, line: &mut [Ink], linear: bool) {
        for pixel in line.iter_mut() {
            *pixel = colored(*pixel, |c| self.apply(c, linear));
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize, linear: bool) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let threads = thread_count(width * height, height);
        let rows = &mut pixels[..height * row_bytes];
        let run = |chunk: &mut [u8]| {
            for row in chunk.chunks_exact_mut(row_bytes) {
                for px in row[..width * 4].chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        let out = self.apply(
                            [
                                BYTE_TO_F32[px[0] as usize],
                                BYTE_TO_F32[px[1] as usize],
                                BYTE_TO_F32[px[2] as usize],
                                1.0,
                            ],
                            linear,
                        );
                        px[0] = swift_min_f32(255.0, swift_max_f32(0.0, out[0] * 255.0)).round() as u8;
                        px[1] = swift_min_f32(255.0, swift_max_f32(0.0, out[1] * 255.0)).round() as u8;
                        px[2] = swift_min_f32(255.0, swift_max_f32(0.0, out[2] * 255.0)).round() as u8;
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        px.copy_from_slice(&ink_to_rgba(colored(ink, |c| self.apply(c, linear))));
                    }
                }
            }
        };
        if threads <= 1 {
            run(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            share(rows.chunks_mut(chunk_bytes), run);
        }
        true
    }
}

#[derive(Clone, Copy, Debug)]
pub struct WhiteBalance {
    red: [f32; 3],
    green: [f32; 3],
    blue: [f32; 3],
}

impl WhiteBalance {
    pub fn new(neutral: f64, target: f64) -> Option<Self> {
        if !(1667.0..=25000.0).contains(&neutral) || !(1667.0..=25000.0).contains(&target) {
            return None;
        }
        let bt = Self::bradford(target);
        let bn = Self::bradford(neutral);
        let ratio = [bt[0] / bn[0], bt[1] / bn[1], bt[2] / bn[2]];
        let adapt = |cones: [f64; 3]| -> [f32; 3] {
            let vx = cones[0] * ratio[0];
            let vy = cones[1] * ratio[1];
            let vz = cones[2] * ratio[2];
            let r = (2.53844798 * vx - 1.29348257 * vy) - 0.04024325 * vz;
            let g = (-0.14600037 * vx + 1.11662241 * vy) - 0.02232852 * vz;
            let b = (-0.04228838 * vx - 0.07159007 * vy) + 1.02250731 * vz;
            [r as f32, g as f32, b as f32]
        };
        Some(Self {
            red: adapt([0.42265804, 0.05569080, 0.02137924]),
            green: adapt([0.49135664, 0.96155621, 0.08764392]),
            blue: adapt([0.02736450, 0.02318937, 0.98074343]),
        })
    }

    fn bradford(kelvin: f64) -> [f64; 3] {
        let t = 1000.0 / kelvin;
        let x = if kelvin <= 4000.0 {
            ((-0.2661239 * t - 0.2343589) * t + 0.8776956) * t + 0.179910
        } else {
            ((-3.0258469 * t + 2.1070379) * t + 0.2226347) * t + 0.24039
        };
        let y = if kelvin <= 2222.0 {
            ((-1.1063814 * x - 1.34811020) * x + 2.18555832) * x - 0.20219683
        } else if kelvin <= 4000.0 {
            ((-0.9549476 * x - 1.37418593) * x + 2.09137015) * x - 0.16748867
        } else {
            ((3.0817580 * x - 5.8733867) * x + 3.75112997) * x - 0.37001483
        };
        let a = x / y;
        let b = ((1.0 - x) - y) / y;
        [(0.8951 * a + 0.2664) - 0.1614 * b, (-0.7502 * a + 1.7135) + 0.0367 * b, (0.0389 * a - 0.0685) + 1.0296 * b]
    }

    #[inline(always)]
    pub fn apply(&self, color: Ink, linear: bool) -> Ink {
        let r = (self.red[0] * color[0] + self.green[0] * color[1]) + self.blue[0] * color[2];
        let g = (self.red[1] * color[0] + self.green[1] * color[1]) + self.blue[1] * color[2];
        let b = (self.red[2] * color[0] + self.green[2] * color[1]) + self.blue[2] * color[2];
        let channel = |c: f32| if linear && c.is_finite() { c } else { swift_min_f32(1.0, swift_max_f32(0.0, c)) };
        [channel(r), channel(g), channel(b), 1.0]
    }

    pub fn apply_row(&self, line: &mut [Ink], linear: bool) {
        for pixel in line.iter_mut() {
            *pixel = colored(*pixel, |c| self.apply(c, linear));
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize, linear: bool) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let threads = thread_count(width * height, height);
        let rows = &mut pixels[..height * row_bytes];
        let run = |chunk: &mut [u8]| {
            for row in chunk.chunks_exact_mut(row_bytes) {
                for px in row[..width * 4].chunks_exact_mut(4) {
                    let a = px[3];
                    if a == 255 {
                        let out = self.apply(
                            [
                                BYTE_TO_F32[px[0] as usize],
                                BYTE_TO_F32[px[1] as usize],
                                BYTE_TO_F32[px[2] as usize],
                                1.0,
                            ],
                            linear,
                        );
                        px[0] = swift_min_f32(255.0, swift_max_f32(0.0, out[0] * 255.0)).round() as u8;
                        px[1] = swift_min_f32(255.0, swift_max_f32(0.0, out[1] * 255.0)).round() as u8;
                        px[2] = swift_min_f32(255.0, swift_max_f32(0.0, out[2] * 255.0)).round() as u8;
                    } else if a == 0 {
                        px[0] = 0;
                        px[1] = 0;
                        px[2] = 0;
                    } else {
                        let ink = rgba_to_ink(px[0], px[1], px[2], a);
                        px.copy_from_slice(&ink_to_rgba(colored(ink, |c| self.apply(c, linear))));
                    }
                }
            }
        };
        if threads <= 1 {
            run(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            share(rows.chunks_mut(chunk_bytes), run);
        }
        true
    }
}
