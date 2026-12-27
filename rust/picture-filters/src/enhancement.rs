use crate::lanes::{Colors, between, change, change_bytes, change_row};
use crate::{Ink, swift_max_f32, swift_min_f32, valid_rgba_layout};

#[derive(Clone, Debug)]
pub struct Enhancement {
    curve: [[f32; 1]; Self::RESOLUTION + 1],
    shadows: f32,
    vibrance: f32,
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
        let mut curve = [[0.0f32]; Self::RESOLUTION + 1];
        for (index, [slot]) in curve.iter_mut().enumerate() {
            let x = encode(index as f32 / Self::RESOLUTION as f32);
            let y = if x < mid { adjust(x, black, mid, lower) } else { adjust(x, mid, white, upper) };
            *slot = decode(swift_min_f32(1.0, swift_max_f32(0.0, (y - black) / span)));
        }
        Some(Self { curve, shadows, vibrance })
    }

    #[inline(always)]
    fn change<const N: usize>(&self, colors: &mut Colors<N>) {
        *colors = colors.each_ref().map(|values| {
            let [toned] = between(&self.curve, values, [0]);
            toned
        });
        self.correct(colors);
    }

    #[inline(never)]
    fn correct<const N: usize>(&self, colors: &mut Colors<N>) {
        change(colors, |[r, g, b]| {
            let peak = swift_max_f32(swift_max_f32(r, g), b);
            let trough = swift_min_f32(swift_min_f32(r, g), b);
            let gain = 1.0 + (self.shadows * (1.0 - peak)) / (0.5 + peak);
            let gray = (0.2126 * r + 0.7152 * g) + 0.0722 * b;
            let amount = self.vibrance * ((1.0 - peak) + trough);
            [r, g, b].map(|v| swift_min_f32(1.0, swift_max_f32(0.0, gain * (v + (v - gray) * amount))))
        });
    }

    #[inline(always)]
    pub fn apply(&self, color: Ink) -> Ink {
        let mut colors = [[color[0]], [color[1]], [color[2]]];
        self.change(&mut colors);
        [colors[0][0], colors[1][0], colors[2][0], 1.0]
    }

    pub fn apply_row(&self, line: &mut [Ink]) {
        change_row(line, |colors, _, _| self.change(colors));
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        change_bytes(pixels, (width, height, row_bytes), || |colors, _, _| self.change(colors))
    }
}
