use crate::{
    BYTE_TO_F32, Ink, byte, colored, ink_to_rgba, rgba_to_ink, swift_max_f32, swift_min_f32, thread_count,
    valid_rgba_layout,
};

#[derive(Clone, Debug)]
pub struct Enhancement {
    curve: Box<[f32; Self::RESOLUTION + 1]>,
    shadows: f32,
    vibrance: f32,
}

const LANES: usize = 8;

#[inline(always)]
fn toned(r: f32, g: f32, b: f32, shadows: f32, vibrance: f32) -> [f32; 3] {
    let peak = swift_max_f32(swift_max_f32(r, g), b);
    let trough = swift_min_f32(swift_min_f32(r, g), b);
    let gain = 1.0 + (shadows * (1.0 - peak)) / (0.5 + peak);
    let gray = (0.2126 * r + 0.7152 * g) + 0.0722 * b;
    let amount = vibrance * ((1.0 - peak) + trough);
    [r, g, b].map(|v| swift_min_f32(1.0, swift_max_f32(0.0, gain * (v + (v - gray) * amount))))
}

impl Enhancement {
    pub const SAMPLE_SIDE: usize = 256;
    const RESOLUTION: usize = 1024;

    pub fn new(
        pixels: &[u8],
        width: usize,
        height: usize,
        encode: impl Fn(f32) -> f32,
        decode: impl Fn(f32) -> f32,
    ) -> Option<Self> {
        let row_bytes = width.checked_mul(4)?;
        if pixels.len() != row_bytes.checked_mul(height)? {
            return None;
        }
        Self::from_strided(pixels, width, height, row_bytes, encode, decode)
    }

    pub fn from_strided(
        pixels: &[u8],
        width: usize,
        height: usize,
        row_bytes: usize,
        encode: impl Fn(f32) -> f32,
        decode: impl Fn(f32) -> f32,
    ) -> Option<Self> {
        if !(1..=Self::SAMPLE_SIDE).contains(&width)
            || !(1..=Self::SAMPLE_SIDE).contains(&height)
            || !valid_rgba_layout(pixels.len(), width, height, row_bytes)
        {
            return None;
        }
        let mut histogram = [0usize; 256];
        let mut samples = 0usize;
        let mut chroma = 0usize;
        let mut above = [-1i32; Self::SAMPLE_SIDE];
        let mut detail = 0i64;
        let edge = |current: i32, previous: i32| -> i64 {
            if previous < 0 {
                return 0;
            }
            let change = ((current - previous).abs() - 3).max(0) as i64;
            change * change
        };
        for row in pixels[..height * row_bytes].chunks_exact(row_bytes) {
            let mut left = -1i32;
            for (x, px) in row[..width * 4].chunks_exact(4).enumerate() {
                let alpha = px[3];
                if alpha == 0 {
                    left = -1;
                    above[x] = -1;
                    continue;
                }
                let r = px[0].min(alpha) as usize;
                let g = px[1].min(alpha) as usize;
                let b = px[2].min(alpha) as usize;
                histogram[r] += 1;
                histogram[g] += 1;
                histogram[b] += 1;
                let low = r.min(g).min(b);
                let high = r.max(g).max(b);
                let brightness = (px[0] as i32 + 2 * px[1] as i32 + px[2] as i32) / 4;
                detail += edge(brightness, left) + edge(brightness, above[x]);
                left = brightness;
                above[x] = brightness;
                chroma += high - low;
                samples += 1;
            }
        }
        if samples == 0 {
            return None;
        }
        let quantile = |fraction: f64| -> f32 {
            let mut remaining = ((3 * samples - 1) as f64 * fraction) as isize;
            for (i, &count) in histogram.iter().enumerate() {
                remaining -= count as isize;
                if remaining < 0 {
                    return i as f32 / 255.0;
                }
            }
            1.0
        };
        let low = quantile(0.001);
        let mid = quantile(0.5);
        let high = quantile(0.999);
        let black = low * swift_max_f32(0.6, 1.0 - 0.8 * low);
        let white = 1.0 - (1.0 - high) * swift_max_f32(0.3, 0.1 + 0.4 * high);
        let lower = quantile(0.25);
        let upper = quantile(0.75);
        let span = white - black;
        let start_bin = (low * 255.0).round() as usize;
        let end_bin = (high * 255.0).round() as usize;
        let gaps = histogram[start_bin..=end_bin].iter().filter(|&&c| c == 0).count();
        let contrast = detail as f32 / samples as f32;
        let continuity = swift_max_f32(0.0, 1.0 - gaps as f32 / 3.0);
        let saturation = chroma as f32 / (samples * 255) as f32;
        let clipped = histogram[0].min(histogram[255]);
        let headroom = swift_max_f32(0.0, 1.0 - (10.0 * clipped as f32) / samples as f32);
        let weight = swift_max_f32(continuity, swift_min_f32(1.0, saturation * 2.0));
        let shadows = ((0.6 * weight) * headroom) / (1.0 + contrast);
        let vibrance = swift_max_f32(0.0, 0.22 - 0.5 * saturation);
        let adjust = |x: f32, start: f32, end: f32, quartile: f32| -> f32 {
            if !(end > start) {
                return start;
            }
            let t = swift_min_f32(1.0, swift_max_f32(0.0, (x - start) / (end - start)));
            let bias = 0.5 - (quartile - start) / (end - start);
            let bend = if x < mid { swift_min_f32(0.0, bias) } else { swift_max_f32(0.0, bias) };
            start + (end - start) * (t + (bend * t) * (1.0 - t))
        };
        let mut curve = Box::new([0.0f32; Self::RESOLUTION + 1]);
        for (index, slot) in curve.iter_mut().enumerate() {
            let x = encode(index as f32 / Self::RESOLUTION as f32);
            let y = if x < mid { adjust(x, black, mid, lower) } else { adjust(x, mid, white, upper) };
            *slot = decode(swift_min_f32(1.0, swift_max_f32(0.0, (y - black) / span)));
        }
        Some(Self { curve, shadows, vibrance })
    }

    #[inline(always)]
    fn tone(&self, value: f32) -> f32 {
        let x = swift_min_f32(1.0, swift_max_f32(0.0, value)) * Self::RESOLUTION as f32;
        let i = (x as usize).min(Self::RESOLUTION - 1);
        self.curve[i] + (self.curve[i + 1] - self.curve[i]) * (x - i as f32)
    }

    #[inline(always)]
    pub fn apply(&self, color: Ink) -> Ink {
        let r = self.tone(color[0]);
        let g = self.tone(color[1]);
        let b = self.tone(color[2]);
        let [r, g, b] = toned(r, g, b, self.shadows, self.vibrance);
        [r, g, b, 1.0]
    }

    pub fn apply_row(&self, line: &mut [Ink]) {
        for pixel in line.iter_mut() {
            *pixel = colored(*pixel, |c| self.apply(c));
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let mut tone_lut = [0.0f32; 256];
        for (i, slot) in tone_lut.iter_mut().enumerate() {
            *slot = self.tone(BYTE_TO_F32[i]);
        }
        let shadows = self.shadows;
        let vibrance = self.vibrance;
        let threads = thread_count(width * height, height);
        let rows = &mut pixels[..height * row_bytes];
        let paint = |px: &mut [u8; 4]| {
            let a = px[3];
            if a == 255 {
                let [r, g, b] = [0, 1, 2].map(|channel| tone_lut[usize::from(px[channel])]);
                let color = toned(r, g, b, shadows, vibrance);
                for (byte_out, color) in px.iter_mut().zip(color) {
                    *byte_out = byte(color * 255.0);
                }
            } else if a == 0 {
                *px = [0; 4];
            } else {
                let ink = rgba_to_ink(px[0], px[1], px[2], a);
                *px = ink_to_rgba(colored(ink, |c| self.apply(c)));
            }
        };
        let process_chunk = |chunk: &mut [u8]| {
            for row in chunk.chunks_exact_mut(row_bytes) {
                let (blocks, rest) = row[..width * 4].as_chunks_mut::<4>().0.as_chunks_mut::<LANES>();
                for block in blocks {
                    if block.iter().all(|px| px[3] == 255) {
                        let mut levels = [[0.0_f32; LANES]; 3];
                        for (lane, px) in block.iter().enumerate() {
                            for (levels, &byte) in levels.iter_mut().zip(px) {
                                levels[lane] = tone_lut[usize::from(byte)];
                            }
                        }
                        let [red, green, blue] = levels;
                        let mut colors = [[0.0_f32; LANES]; 3];
                        for lane in 0..LANES {
                            let (r, g, b) = (red[lane], green[lane], blue[lane]);
                            let [r, g, b] = toned(r, g, b, shadows, vibrance);
                            (colors[0][lane], colors[1][lane], colors[2][lane]) = (r, g, b);
                        }
                        for (lane, px) in block.iter_mut().enumerate() {
                            for (byte_out, color) in px.iter_mut().zip(&colors) {
                                *byte_out = byte(color[lane] * 255.0);
                            }
                        }
                    } else {
                        block.iter_mut().for_each(&paint);
                    }
                }
                rest.iter_mut().for_each(&paint);
            }
        };
        if threads <= 1 {
            process_chunk(rows);
        } else {
            let chunk_bytes = height.div_ceil(threads) * row_bytes;
            std::thread::scope(|scope| {
                for chunk in rows.chunks_mut(chunk_bytes) {
                    scope.spawn(move || process_chunk(chunk));
                }
            });
        }
        true
    }
}
