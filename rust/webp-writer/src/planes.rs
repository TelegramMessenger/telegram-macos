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

fn straight(pixel: &[u8]) -> [u32; 4] {
    let a = u32::from(pixel[3]);
    let channel = |c: u8| if a == 0 || a == 255 { u32::from(c) } else { ((u32::from(c) * 255 + a / 2) / a).min(255) };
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
        let opaque = rgba.as_chunks::<4>().0.iter().all(|p| p[3] == 255);
        if !opaque {
            planes.alpha = rgba.as_chunks::<4>().0.iter().map(|p| p[3]).collect()
        }
        let linear = &*LINEAR;
        let gamma = &*GAMMA;
        for y in (0..height).step_by(2) {
            let top = y * width;
            let bottom = (y + 1).min(height - 1) * width;
            for x in (0..width).step_by(2) {
                let right = (x + 1).min(width - 1);
                let places = [top + x, top + right, bottom + x, bottom + right];
                let pixels = places.map(|i| straight(&rgba[4 * i..4 * i + 4]));
                for (i, pixel) in places.into_iter().zip(pixels) {
                    planes.luma[i] = luma(pixel)
                }
                let alpha = pixels.iter().map(|p| p[3]).sum::<u32>();
                let weighted = alpha != 0 && alpha != 1020;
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
                let i = y / 2 * cw + x / 2;
                planes.chroma[0][i] = chroma(-9719 * r - 19081 * g + 28800 * b);
                planes.chroma[1][i] = chroma(28800 * r - 24116 * g - 4684 * b);
            }
        }
        if !opaque {
            planes.flatten()
        }
        planes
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
