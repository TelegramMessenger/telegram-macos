use super::picture::Image;
use super::shade::{Canvas, byte, mix, smoothstep};

#[derive(Clone, Copy, Debug)]
pub struct Dust<'a> {
    pub grains: &'a [[f32; 8]],
    pub background: f32,
    pub canvas: Canvas,
    pub origin: [f32; 2],
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Grains {
    pub left: usize,
    pub top: usize,
    pub image: Image,
}

const CHUNK: usize = 32;

struct Grain {
    x: f32,
    y: f32,
    radius: f32,
    corners: [f32; 4],
    gray: f32,
}

#[inline(always)]
fn blend(gray: f32, alpha: f32, pixel: &mut [u8; 4]) {
    let inv = 1.0 - alpha;
    let g = byte(gray * alpha * 255.0 + f32::from(pixel[0]) * inv);
    let a = byte(alpha * 255.0 + f32::from(pixel[3]) * inv);
    *pixel = [g, g, g, a];
}

#[inline(always)]
fn blend_solid(gray_a: f32, a_255: f32, inv: f32, pixel: &mut [u8; 4]) {
    let g = byte(gray_a + f32::from(pixel[0]) * inv);
    let a = byte(a_255 + f32::from(pixel[3]) * inv);
    *pixel = [g, g, g, a];
}

impl Grain {
    #[inline]
    fn new(
        background: f32,
        canvas: Canvas,
        origin: [f32; 2],
        rows: usize,
        [x, y, radius, alpha, shade, ..]: [f32; 8],
    ) -> Option<Self> {
        if !(alpha > 0.0) || !(radius > 0.0) {
            return None;
        }
        let Canvas { width, height, scale } = canvas;
        let (x, y) = (origin[0] + x, origin[1] + y);
        let (x0, x1, y0, y1) = (x - radius, x + radius, y - radius, y + radius);
        if x1 <= 4.0 || x0 >= width - 4.0 || y1 <= 4.0 || y0 >= height - 8.0 {
            return None;
        }
        let corners = if x0 >= 20.0 && x1 <= width - 20.0 && y0 >= 28.0 && y1 <= height - 40.0 {
            [alpha; 4]
        } else {
            let across = |v: f32| smoothstep(4.0, 20.0, v) * smoothstep(4.0, 20.0, width - v);
            let up = |v: f32| smoothstep(4.0, 28.0, v) * smoothstep(8.0, 40.0, height - v);
            let (left, right, low, high) = (across(x0), across(x1), up(y0), up(y1));
            let corners = [left * low, right * low, left * high, right * high].map(|corner| corner * alpha);
            if !corners.iter().any(|corner| *corner > 0.0) {
                return None;
            }
            corners
        };
        let gray = mix(background, if background > 0.5 { 0.52 } else { 0.8 }, shade);
        Some(Self { x: x * scale, y: rows as f32 - y * scale, radius: radius * scale, corners, gray })
    }

    #[inline(always)]
    fn is_uniform(&self) -> bool {
        let [a, b, c, d] = self.corners;
        a == b && a == c && a == d
    }

    #[inline(always)]
    fn put_ring_uniform(
        &self,
        pixels: &mut [[u8; 4]],
        line: usize,
        start_x: i64,
        col_lo: i64,
        col_hi: i64,
        y_sq: f32,
        fade: f32,
    ) {
        let mut column = col_lo;
        while column < col_hi {
            let count = ((col_hi - column) as usize).min(CHUNK);
            let mut alphas = [0.0f32; CHUNK];
            for (step, slot) in alphas[..count].iter_mut().enumerate() {
                let x = (((column + step as i64) as i32) as f32 + 0.5 - self.x) / self.radius;
                let distance = x * x + y_sq;
                *slot = fade * (1.0 - smoothstep(0.4, 1.0, distance.sqrt()));
            }
            let first = line + (column - start_x) as usize;
            for (pixel, &alpha) in pixels[first..first + count].iter_mut().zip(&alphas[..count]) {
                blend(self.gray, alpha, pixel);
            }
            column += count as i64;
        }
    }

    fn put(&self, pixels: &mut [[u8; 4]], width: usize, start: [i64; 2], end: [i64; 2]) {
        let row_first = ((self.y - self.radius) as i64).max(start[1]);
        let row_last = ((self.y + self.radius) as i64 + 1).min(end[1]);
        let col_bound_lo = ((self.x - self.radius) as i64).max(start[0]);
        let col_bound_hi = ((self.x + self.radius) as i64 + 1).min(end[0]);
        if row_first >= row_last || col_bound_lo >= col_bound_hi {
            return;
        }
        let max_span = (col_bound_hi - col_bound_lo) as usize;
        let [near_left, near_right, far_left, far_right] = self.corners;
        let uniform = self.is_uniform();
        if max_span <= 6 {
            let (gray_a, a_255, inv) = if uniform {
                (self.gray * near_left * 255.0, near_left * 255.0, 1.0 - near_left)
            } else {
                (0.0, 0.0, 0.0)
            };
            for row in row_first..row_last {
                let y = (self.y - row as f32 - 0.5) / self.radius;
                let y_sq = y * y;
                if y_sq >= 1.0 {
                    continue;
                }
                let high = (y + 1.0) / 2.0;
                let first = (row - start[1]) as usize * width + (col_bound_lo - start[0]) as usize;
                for (step, pixel) in pixels[first..first + max_span].iter_mut().enumerate() {
                    let x = (((col_bound_lo + step as i64) as i32) as f32 + 0.5 - self.x) / self.radius;
                    let distance = x * x + y_sq;
                    if distance >= 1.0 {
                        continue;
                    }
                    if uniform {
                        if distance <= 0.16 {
                            blend_solid(gray_a, a_255, inv, pixel);
                        } else {
                            let alpha = near_left * (1.0 - smoothstep(0.4, 1.0, distance.sqrt()));
                            if alpha > 0.0 {
                                blend(self.gray, alpha, pixel);
                            }
                        }
                    } else {
                        let right = (x + 1.0) / 2.0;
                        let fade = if right + high <= 1.0 {
                            near_left + (near_right - near_left) * right + (far_left - near_left) * high
                        } else {
                            far_right + (far_left - far_right) * (1.0 - right) + (near_right - far_right) * (1.0 - high)
                        };
                        let alpha = if distance <= 0.16 {
                            fade
                        } else {
                            fade * (1.0 - smoothstep(0.4, 1.0, distance.sqrt()))
                        };
                        if alpha > 0.0 {
                            blend(self.gray, alpha, pixel);
                        }
                    }
                }
            }
            return;
        }
        if uniform {
            let fade = near_left;
            if max_span <= 16 {
                for row in row_first..row_last {
                    let y = (self.y - row as f32 - 0.5) / self.radius;
                    let y_sq = y * y;
                    if y_sq >= 1.0 {
                        continue;
                    }
                    let line = (row - start[1]) as usize * width;
                    self.put_ring_uniform(pixels, line, start[0], col_bound_lo, col_bound_hi, y_sq, fade);
                }
                return;
            }
            let gray_a = self.gray * fade * 255.0;
            let a_255 = fade * 255.0;
            let inv = 1.0 - fade;
            for row in row_first..row_last {
                let y = (self.y - row as f32 - 0.5) / self.radius;
                let y_sq = y * y;
                if y_sq >= 1.0 {
                    continue;
                }
                let half = self.radius * (1.0 - y_sq).sqrt();
                let col_lo = ((self.x - 0.5 - half).floor() as i64).max(col_bound_lo);
                let col_hi = ((self.x - 0.5 + half).ceil() as i64 + 1).min(col_bound_hi);
                if col_lo >= col_hi {
                    continue;
                }
                let line = (row - start[1]) as usize * width;
                if y_sq < 0.16 {
                    let core_half = (self.radius * (0.16 - y_sq).sqrt() - 0.01).max(0.0);
                    let core_lo = ((self.x - 0.5 - core_half).ceil() as i64).clamp(col_lo, col_hi);
                    let core_hi = ((self.x - 0.5 + core_half).floor() as i64 + 1).clamp(core_lo, col_hi);
                    if core_lo < core_hi {
                        self.put_ring_uniform(pixels, line, start[0], col_lo, core_lo, y_sq, fade);
                        let first = line + (core_lo - start[0]) as usize;
                        let count = (core_hi - core_lo) as usize;
                        for pixel in &mut pixels[first..first + count] {
                            blend_solid(gray_a, a_255, inv, pixel);
                        }
                        self.put_ring_uniform(pixels, line, start[0], core_hi, col_hi, y_sq, fade);
                        continue;
                    }
                }
                self.put_ring_uniform(pixels, line, start[0], col_lo, col_hi, y_sq, fade);
            }
            return;
        }
        for row in row_first..row_last {
            let y = (self.y - row as f32 - 0.5) / self.radius;
            let y_sq = y * y;
            if y_sq >= 1.0 {
                continue;
            }
            let (col_lo, col_hi) = if max_span > 16 {
                let half = self.radius * (1.0 - y_sq).sqrt();
                (
                    ((self.x - 0.5 - half).floor() as i64).max(col_bound_lo),
                    ((self.x - 0.5 + half).ceil() as i64 + 1).min(col_bound_hi),
                )
            } else {
                (col_bound_lo, col_bound_hi)
            };
            if col_lo >= col_hi {
                continue;
            }
            let high = (y + 1.0) / 2.0;
            let line = (row - start[1]) as usize * width;
            let mut column = col_lo;
            while column < col_hi {
                let count = ((col_hi - column) as usize).min(CHUNK);
                let mut alphas = [0.0f32; CHUNK];
                for (step, slot) in alphas[..count].iter_mut().enumerate() {
                    let x = (((column + step as i64) as i32) as f32 + 0.5 - self.x) / self.radius;
                    let distance = x * x + y_sq;
                    let right = (x + 1.0) / 2.0;
                    let fade = if right + high <= 1.0 {
                        near_left + (near_right - near_left) * right + (far_left - near_left) * high
                    } else {
                        far_right + (far_left - far_right) * (1.0 - right) + (near_right - far_right) * (1.0 - high)
                    };
                    *slot = fade * (1.0 - smoothstep(0.4, 1.0, distance.sqrt()));
                }
                let first = line + (column - start[0]) as usize;
                for (pixel, &alpha) in pixels[first..first + count].iter_mut().zip(&alphas[..count]) {
                    blend(self.gray, alpha, pixel);
                }
                column += count as i64;
            }
        }
    }
}

pub struct Cloud {
    grains: Vec<Grain>,
    start: [i64; 2],
    end: [i64; 2],
}

impl Cloud {
    pub fn new(
        background: f32,
        canvas: Canvas,
        origin: [f32; 2],
        grains: impl Iterator<Item = [f32; 8]>,
    ) -> Option<Self> {
        let (columns, rows) = canvas.pixels()?;
        let mut out = Vec::new();
        let (mut least, mut most, mut reach) = ([f32::INFINITY; 2], [f32::NEG_INFINITY; 2], 0f32);
        for grain in grains {
            let Some(grain) = Grain::new(background, canvas, origin, rows, grain) else {
                continue;
            };
            least = [least[0].min(grain.x), least[1].min(grain.y)];
            most = [most[0].max(grain.x), most[1].max(grain.y)];
            reach = reach.max(grain.radius);
            out.push(grain);
        }
        if out.is_empty() {
            return None;
        }
        let start = least.map(|place| ((place - reach) as i64).max(0));
        let end =
            [(most[0], columns), (most[1], rows)].map(|(place, side)| ((place + reach) as i64 + 1).min(side as i64));
        (end[0] > start[0] && end[1] > start[1]).then_some(Self { grains: out, start, end })
    }

    pub fn corner(&self) -> [usize; 2] {
        self.start.map(|side| side as usize)
    }

    pub fn size(&self) -> [usize; 2] {
        [0, 1].map(|axis| (self.end[axis] - self.start[axis]) as usize)
    }

    pub fn draw_into(&self, pixels: &mut [u8]) -> bool {
        let [width, height] = self.size();
        if pixels.len() != width * height * 4 {
            return false;
        }
        pixels.fill(0);
        let rgba = pixels.as_chunks_mut().0;
        self.grains.iter().for_each(|grain| grain.put(rgba, width, self.start, self.end));
        true
    }
}

pub fn draw_grains(dust: &Dust) -> Option<Grains> {
    let cloud = Cloud::new(dust.background, dust.canvas, dust.origin, dust.grains.iter().copied())?;
    let ([left, top], [width, height]) = (cloud.corner(), cloud.size());
    let mut pixels = vec![0; width * height * 4];
    cloud.draw_into(&mut pixels).then_some(Grains { left, top, image: Image { width, height, pixels } })
}
