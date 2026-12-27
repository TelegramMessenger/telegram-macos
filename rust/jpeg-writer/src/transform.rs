use crate::tables::{ZIGZAG, ZIGZAG_INDEX, transpose};

type Row = [i32; 8];
pub type Samples = [Row; 8];

pub struct Quantizer {
    correction: [u16; 64],
    reciprocal: [u16; 64],
    scale: [u16; 64],
}

impl Quantizer {
    pub fn new(table: [u8; 64]) -> Self {
        let mut result = Self { correction: [0; 64], reciprocal: [0; 64], scale: [0; 64] };
        for (i, value) in table.into_iter().enumerate() {
            let d = u32::from(value) * 8;
            let mut shift = 47 - d.leading_zeros();
            let mut reciprocal = (1 << shift) / d;
            let mut correction = d / 2;
            let rest = (1 << shift) % d;
            if rest == 0 {
                reciprocal /= 2;
                shift -= 1
            } else if rest <= d / 2 {
                correction += 1
            } else {
                reciprocal += 1
            }
            result.correction[i] = correction as u16;
            result.reciprocal[i] = reciprocal as u16;
            result.scale[i] = 1 << (32 - shift);
        }
        result
    }

    #[inline]
    fn level(&self, index: usize, magnitude: u16) -> u16 {
        let high = |v: u16, factor: u16| ((u32::from(v) * u32::from(factor)) >> 16) as u16;
        let corrected = magnitude + self.correction[index];
        high(high(corrected, self.reciprocal[index]), self.scale[index])
    }

    pub fn convert(&self, samples: &Samples) -> Block {
        let pixel = samples[0][0];
        if samples.iter().all(|row| *row == [pixel; 8]) {
            let v = pixel * 64;
            let level = self.level(0, v.unsigned_abs() as u16);
            return Block { dc: v.signum() * level as i32, levels: [0; 64], present: [0; 3] };
        }
        let values = pass::<true>(&pass::<false>(samples));
        let mut natural = [0u16; 64];
        let mut found = [0u16; 8];
        for (y, row) in values.iter().enumerate() {
            for (x, &v) in row.iter().enumerate() {
                let i = y * 8 + x;
                let v = v as i16;
                let level = self.level(i, v.unsigned_abs());
                natural[i] = (level << 1) | u16::from(v < 0);
                found[x] |= u16::from(level != 0) << y;
            }
        }
        let mut mask = u64::from_le_bytes(found.map(|v| v as u8));
        let dc = (natural[0] >> 1) as i32;
        let mut block = Block { dc: if natural[0] & 1 == 0 { dc } else { -dc }, levels: natural, present: [0; 3] };
        mask &= !1;
        while mask != 0 {
            let index = mask.trailing_zeros() as usize;
            let i = transpose(index);
            mask &= mask - 1;
            let packed = natural[i];
            let bit = 1u64 << ZIGZAG_INDEX[index];
            block.present[0] |= bit;
            block.present[1] |= if packed > 3 { bit } else { 0 };
            block.present[2] |= if packed > 7 { bit } else { 0 };
        }
        block
    }
}

#[derive(Clone, Copy)]
pub struct Block {
    pub dc: i32,
    pub levels: [u16; 64],
    pub present: [u64; 3],
}

impl Block {
    #[inline]
    pub fn packed(&self, position: usize) -> u16 {
        self.levels[ZIGZAG[position]]
    }
}

#[inline]
fn pass<const FINAL: bool>(input: &Samples) -> Samples {
    let mut out = [[0; 8]; 8];
    for (i, &[a, b, c, d, e, f, g, h]) in input.iter().enumerate() {
        let (outer, inner, second, third) = (a + h, d + e, b + g, c + f);
        let (whole, middle) = (outer + inner, second + third);
        let (wing, core) = (outer - inner, second - third);
        let (p, q, r, s) = (d - e, c - f, b - g, a - h);
        let pair = |x: i32, y: i32, u: i32, v: i32| i32::from(x as i16) * u + i32::from(y as i16) * v;
        let odd = pair(p + r, q + s, -6436, 9633);
        let even = pair(p + r, q + s, 9633, 6437);
        let shift = if FINAL { 15 } else { 11 };
        let narrow = |v: i32| (v + (1 << (shift - 1))) >> shift;
        let scaled = |v: i32| if FINAL { (v + 2) >> 2 } else { v << 2 };
        out[0][i] = scaled(whole + middle);
        out[4][i] = scaled(whole - middle);
        out[2][i] = narrow(pair(wing, core, 10703, 4433));
        out[6][i] = narrow(pair(wing, core, 4433, -10704));
        out[7][i] = narrow(pair(p, s, -4927, -7373) + odd);
        out[1][i] = narrow(pair(p, s, -7373, 4926) + even);
        out[5][i] = narrow(pair(q, r, -4176, -20995) + even);
        out[3][i] = narrow(pair(q, r, -20995, 4177) + odd);
    }
    out
}

pub struct Tile {
    pub luma: [Samples; 4],
    pub chroma: [Samples; 2],
}

impl Tile {
    #[inline(always)]
    pub fn read<const RGBA: bool>(rows: &[[u8; 4]], width: usize, left: usize) -> Self {
        if left + 16 <= width && rows.len() == 16 * width {
            return Self::full::<RGBA>(rows, width, left);
        }
        Self::padded::<RGBA>(rows, width, left)
    }

    #[inline(never)]
    fn padded<const RGBA: bool>(rows: &[[u8; 4]], width: usize, left: usize) -> Self {
        let lines = rows.len() / width;
        let mut pixels = [[0u8; 4]; 256];
        for (y, target) in pixels.as_chunks_mut::<16>().0.iter_mut().enumerate() {
            let start = y.min(lines - 1) * width;
            for (x, pixel) in target.iter_mut().enumerate() {
                *pixel = rows[start + (left + x).min(width - 1)];
            }
        }
        let mut tile = Self::full::<RGBA>(&pixels, 16, 0);
        let n = lines.div_ceil(2);
        for plane in &mut tile.chroma {
            let last = plane[n - 1];
            plane[n..].fill(last);
        }
        tile
    }

    #[inline(always)]
    fn full<const RGBA: bool>(rows: &[[u8; 4]], width: usize, left: usize) -> Self {
        let mut tile = Tile { luma: [[[0; 8]; 8]; 4], chroma: [[[0; 8]; 8]; 2] };
        let mut uv = [[[0i32; 16]; 2]; 2];
        for y in 0..16 {
            let start = y * width + left;
            let row = &rows[start..start + 16];
            for part in 0..2 {
                let pixels = row.as_chunks::<8>().0[part];
                for (x, pixel) in pixels.into_iter().enumerate() {
                    let word = u32::from_le_bytes(pixel);
                    let red = (word & 255) as i32;
                    let g = ((word >> 8) & 255) as i32;
                    let blue = ((word >> 16) & 255) as i32;
                    let a = (word >> 24) as i32;
                    let (r, g, b) = if RGBA {
                        (255 + (red - a).min(0), 255 + (g - a).min(0), 255 + (blue - a).min(0))
                    } else {
                        (blue, g, red)
                    };
                    let dr = i32::from((r - g) as i16);
                    let db = i32::from((b - g) as i16);
                    tile.luma[y / 8 * 2 + part][y % 8][x] =
                        g + ((19595 * dr + 7471 * db - (127 * 65536 + 32768)) >> 16);
                    uv[0][y % 2][part * 8 + x] = (32768 * db - 11059 * dr + 32767) >> 16;
                    uv[1][y % 2][part * 8 + x] = (32768 * dr - 5329 * db + 32767) >> 16;
                }
            }
            if y % 2 == 1 {
                for (plane, [top, bottom]) in tile.chroma.iter_mut().zip(&uv) {
                    for (i, v) in plane[y / 2].iter_mut().enumerate() {
                        let x = i * 2;
                        *v = (top[x] + top[x + 1] + bottom[x] + bottom[x + 1] + 1 + (i % 2) as i32) >> 2;
                    }
                }
            }
        }
        tile
    }
}
