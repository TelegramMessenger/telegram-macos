use crate::threads::{count, share};
use std::array;
use std::sync::LazyLock;

static LINEAR: LazyLock<[u32; 256]> =
    LazyLock::new(|| array::from_fn(|i| ((i as f64 / 255.).powf(0.8) * 4095. + 0.5) as u32));
static GAMMA: LazyLock<[u32; 33]> =
    LazyLock::new(|| array::from_fn(|i| (255. * (128. / 4095. * i as f64).powf(1. / 0.8) + 0.5) as u32));

pub struct Planes {
    pub width: usize,
    pub height: usize,
    pub luma: Vec<u8>,
    pub chroma: [Vec<u8>; 2],
    pub alpha: Vec<u8>,
}

#[inline(always)]
fn straight<const OPAQUE: bool>(pixel: [u8; 4]) -> [u32; 4] {
    let a = u32::from(pixel[3]);
    if OPAQUE {
        return pixel.map(u32::from);
    }
    const RECIPROCALS: [u32; 256] = {
        let mut table = [0; 256];
        let mut i = 1;
        while i < 256 {
            table[i] = (1u32 << 24).div_ceil(i as u32);
            i += 1;
        }
        table[0] = table[255];
        table
    };
    let reciprocal = u64::from(RECIPROCALS[a as usize]);
    let channel = |c: u8| ((u64::from(u32::from(c) * 255 + a / 2) * reciprocal) >> 24).min(255) as u32;
    [channel(pixel[0]), channel(pixel[1]), channel(pixel[2]), a]
}

fn luma([r, g, b, _]: [u32; 4]) -> u8 {
    ((16839 * r + 33059 * g + 6420 * b + (1 << 15) + (16 << 16)) >> 16) as u8
}

impl Planes {
    pub fn new(width: usize, height: usize, rgba: &[u8]) -> Self {
        let cw = width.div_ceil(2);
        let mut planes = Self {
            width,
            height,
            luma: vec![0; width * height],
            chroma: array::from_fn(|_| vec![0; cw * height.div_ceil(2)]),
            alpha: Vec::new(),
        };
        let pixels = rgba.as_chunks::<4>().0;
        if pixels.iter().all(|p| p[3] == 255) {
            planes.convert::<true>(pixels);
        } else {
            planes.alpha = pixels.iter().map(|p| p[3]).collect();
            planes.convert::<false>(pixels);
            planes.flatten()
        }
        planes
    }

    pub fn threads(&self) -> usize {
        count(self.width.div_ceil(16) * self.height.div_ceil(16))
    }

    fn convert<const OPAQUE: bool>(&mut self, rgba: &[[u8; 4]]) {
        let width = self.width;
        let cw = width.div_ceil(2);
        let threads = self.threads();
        let linear = &*LINEAR;
        let gamma = &*GAMMA;
        let [u, v] = &mut self.chroma;
        let rows = rgba.chunks(2 * width).zip(self.luma.chunks_mut(2 * width));
        let rows = rows.zip(u.chunks_exact_mut(cw).zip(v.chunks_exact_mut(cw)));
        share(threads, rows, |((src, luma_rows), (u, v))| {
            let (top, bottom) = src.split_at(width);
            let bottom = if bottom.is_empty() { top } else { bottom };
            let (y0, y1) = luma_rows.split_at_mut(width);
            for (i, (u, v)) in u.iter_mut().zip(v).enumerate() {
                let x = i * 2;
                let right = (x + 1).min(width - 1);
                let pixels = [
                    straight::<OPAQUE>(top[x]),
                    straight::<OPAQUE>(top[right]),
                    straight::<OPAQUE>(bottom[x]),
                    straight::<OPAQUE>(bottom[right]),
                ];
                y0[x] = luma(pixels[0]);
                y0[right] = luma(pixels[1]);
                if !y1.is_empty() {
                    y1[x] = luma(pixels[2]);
                    y1[right] = luma(pixels[3]);
                }
                let alpha = pixels.iter().map(|p| p[3]).sum::<u32>();
                let weighted = !OPAQUE && alpha != 0 && alpha != 1020;
                let scale = if weighted { (1 << 19) / alpha } else { 0 };
                let average = |channel: usize| {
                    let mut sum = 0;
                    for pixel in pixels {
                        let value = linear[pixel[channel] as usize];
                        sum += if weighted { pixel[3] * value } else { value };
                    }
                    let v = if weighted { (sum * scale) >> 17 } else { sum };
                    let i = (v >> 9) as usize;
                    let rest = v & 511;
                    ((gamma[i + 1] * rest + gamma[i] * (512 - rest) + 64) >> 7) as i32
                };
                let [r, g, b] = array::from_fn(average);
                let chroma = |v: i32| ((v + (1 << 17) + (128 << 18)) >> 18).clamp(0, 255) as u8;
                *u = chroma(-9719 * r - 19081 * g + 28800 * b);
                *v = chroma(28800 * r - 24116 * g - 4684 * b);
            }
        });
    }

    fn flatten(&mut self) {
        let w = self.width;
        let cw = w.div_ceil(2);
        for top in (0..self.height).step_by(8) {
            let mut fill = None;
            let h = (self.height - top).min(8);
            for left in (0..w).step_by(8) {
                let len = (w - left).min(8);
                let rows = (top..top + h).map(|y| y * w + left);
                let mut sum = 0u32;
                let mut count = 0;
                for row in rows.clone() {
                    for i in row..row + len {
                        if self.alpha[i] != 0 {
                            sum += u32::from(self.luma[i]);
                            count += 1
                        }
                    }
                }
                if count > 0 {
                    fill = None;
                    if count != len * h {
                        let mean = (sum / count as u32) as u8;
                        for row in rows {
                            for i in row..row + len {
                                if self.alpha[i] == 0 {
                                    self.luma[i] = mean
                                }
                            }
                        }
                    }
                } else if h == 8 && len == 8 {
                    let start = top / 2 * cw + left / 2;
                    let (y, u, v) =
                        *fill.get_or_insert((self.luma[top * w + left], self.chroma[0][start], self.chroma[1][start]));
                    for row in rows {
                        self.luma[row..row + 8].fill(y)
                    }
                    for row in (start..start + 4 * cw).step_by(cw) {
                        self.chroma[0][row..row + 4].fill(u);
                        self.chroma[1][row..row + 4].fill(v);
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reciprocal_matches_every_channel_and_alpha() {
        for a in 0..=255u32 {
            for c in 0..=255u32 {
                let expected = (c * 255 + a / 2).checked_div(a).unwrap_or(c).min(255);
                assert_eq!(straight::<false>([c as u8, 0, 0, a as u8])[0], expected);
            }
        }
    }
}
