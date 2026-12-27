use super::{Block, Grid, Jpeg};
use std::sync::LazyLock;

type Wave = [f32; 8];

static WAVES: LazyLock<[Wave; 8]> = LazyLock::new(|| {
    std::array::from_fn(|i| {
        let scale = if i == 0 { 0.125f64.sqrt() } else { 0.5 };
        std::array::from_fn(|x| (scale * (((2 * x + 1) * i) as f64 * std::f64::consts::PI / 16.0).cos()) as f32)
    })
});

fn sample(x: f32) -> u8 {
    ((x + 128.0) + 0.5) as u8
}

fn samples(block: &Block, scale: &[f32; 64]) -> [[u8; 8]; 8] {
    if block[1..].iter().all(|&x| x == 0) {
        let value = (block[0] as f32 * scale[0] / 8.0 + 128.0).round() as u8;
        return [[value; 8]; 8];
    }
    let waves = &*WAVES;
    let mut rows = [[0.0f32; 8]; 8];
    for ((source, table), down) in block.as_chunks::<8>().0.iter().zip(scale.as_chunks::<8>().0).zip(waves) {
        if source.iter().all(|&x| x == 0) {
            continue;
        }
        let mut sum = [0.0; 8];
        for i in 0..8 {
            let amplitude = source[i] as f32 * table[i];
            if amplitude != 0.0 {
                for (x, w) in sum.iter_mut().zip(waves[i]) {
                    *x += amplitude * w;
                }
            }
        }
        for (row, &y) in rows.iter_mut().zip(down) {
            for (pixel, x) in row.iter_mut().zip(sum) {
                *pixel += x * y;
            }
        }
    }
    rows.map(|row| row.map(sample))
}

fn store<const CHANNELS: usize>(output: &mut [u8], src: &[u8; 8], channel: usize, twice: bool) {
    if twice {
        for (pixel, &level) in output.as_chunks_mut::<CHANNELS>().0.iter_mut().zip(src.iter().flat_map(|s| [s, s])) {
            pixel[channel] = level;
        }
    } else {
        for (pixel, &level) in output.as_chunks_mut::<CHANNELS>().0.iter_mut().zip(src) {
            pixel[channel] = level;
        }
    }
}

impl Jpeg {
    pub(super) fn put(
        &mut self,
        channel: usize,
        max: Grid,
        factor: Grid,
        block: Grid,
        values: &Block,
        scale: &[f32; 64],
    ) {
        let bounds = |i: usize, max: usize, step: usize| {
            if step == max {
                (i * 8, i * 8 + 8)
            } else if step * 2 == max {
                (i * 16, i * 16 + 16)
            } else {
                ((i * 8 * max).div_ceil(step), ((i + 1) * 8 * max).div_ceil(step))
            }
        };
        let (start, right) = bounds(block.x, max.x, factor.x);
        let (top, bottom) = bounds(block.y, max.y, factor.y);
        if start >= self.width || top >= self.height {
            return;
        }
        let end = self.width.min(right);
        let bottom = self.height.min(bottom);
        let tile = samples(values, scale);
        for y in top..bottom {
            let src = if factor.y == max.y {
                &tile[y % 8]
            } else if factor.y * 2 == max.y {
                &tile[(y / 2) % 8]
            } else {
                &tile[y * factor.y / max.y % 8]
            };
            let index = (y * self.width + start) * self.components;
            let out = &mut self.samples[index..index + (end - start) * self.components];
            let twice = max.x == factor.x * 2;
            if max.x == factor.x || twice {
                match self.components {
                    1 => out.copy_from_slice(&src[..out.len()]),
                    3 => store::<3>(out, src, channel, twice),
                    _ => store::<4>(out, src, channel, twice),
                }
            } else {
                for (x, pixel) in (start..end).zip(out.chunks_exact_mut(self.components)) {
                    pixel[channel] = src[x * factor.x / max.x % 8];
                }
            }
        }
    }

    pub(super) fn mix(&mut self) {
        if self.components == 4 {
            mix::<4>(&mut self.samples);
        } else {
            mix::<3>(&mut self.samples);
        }
    }
}

fn mix<const N: usize>(samples: &mut [u8]) {
    for pixel in samples.as_chunks_mut::<N>().0 {
        let light = ((pixel[0] as i32) << 16) + 32768;
        let blue = pixel[1] as i32 - 128;
        let red = pixel[2] as i32 - 128;
        let inverted = if N == 4 { 255 } else { 0 };
        let clamp = |v: i32| ((v >> 16).clamp(0, 255) as u8) ^ inverted;
        pixel[0] = clamp(light + 91881 * red);
        pixel[1] = clamp(light - 22554 * blue - 46802 * red);
        pixel[2] = clamp(light + 116130 * blue);
    }
}

#[test]
fn shifted_samples_round_like_swift_on_both_sides_of_every_half() {
    for i in -129..=128 {
        let boundary = i as f32 + 0.5;
        for x in [boundary.next_down(), boundary, boundary.next_up()] {
            assert_eq!(sample(x), (x + 128.0).round() as u8);
        }
    }
}
