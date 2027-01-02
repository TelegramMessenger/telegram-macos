use crate::share;
use std::array;
use std::sync::LazyLock;

static LINEAR: LazyLock<[u32; 256]> =
    LazyLock::new(|| array::from_fn(|i| ((i as f64 / 255.).powf(0.8) * 4095. + 0.5) as u32));
static GAMMA: LazyLock<[u32; 33]> =
    LazyLock::new(|| array::from_fn(|i| (255. * (128. / 4095. * i as f64).powf(1. / 0.8) + 0.5) as u32));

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

const SCALES: [u32; 1021] = {
    let mut table = [0; 1021];
    let mut i = 1;
    while i < 1020 {
        table[i] = (1u32 << 19) / i as u32;
        i += 1;
    }
    table
};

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
    let reciprocal = u64::from(RECIPROCALS[a as usize]);
    let channel = |c: u8| ((u64::from(u32::from(c) * 255 + a / 2) * reciprocal) >> 24).min(255) as u32;
    [channel(pixel[0]), channel(pixel[1]), channel(pixel[2]), a]
}

#[inline(always)]
fn luma([r, g, b, _]: [u32; 4]) -> u8 {
    ((16839 * r + 33059 * g + 6420 * b + (1 << 15) + (16 << 16)) >> 16) as u8
}

#[inline(always)]
fn gamma_of(v: u32, gamma: &[u32; 33]) -> i32 {
    let i = (v >> 9) as usize;
    let rest = v & 511;
    ((gamma[i + 1] * rest + gamma[i] * (512 - rest) + 64) >> 7) as i32
}

#[inline(always)]
fn chroma_uv(r: i32, g: i32, b: i32) -> (u8, u8) {
    let u = ((-9719 * r - 19081 * g + 28800 * b + (1 << 17) + (128 << 18)) >> 18).clamp(0, 255) as u8;
    let v = ((28800 * r - 24116 * g - 4684 * b + (1 << 17) + (128 << 18)) >> 18).clamp(0, 255) as u8;
    (u, v)
}

#[inline(always)]
fn block_unweighted(
    p0: [u32; 4],
    p1: [u32; 4],
    p2: [u32; 4],
    p3: [u32; 4],
    linear: &[u32; 256],
    gamma: &[u32; 33],
) -> (u8, u8) {
    let avg = |ch: usize| {
        gamma_of(
            linear[p0[ch] as usize] + linear[p1[ch] as usize] + linear[p2[ch] as usize] + linear[p3[ch] as usize],
            gamma,
        )
    };
    chroma_uv(avg(0), avg(1), avg(2))
}

#[inline(always)]
fn block_weighted(
    p0: [u32; 4],
    p1: [u32; 4],
    p2: [u32; 4],
    p3: [u32; 4],
    alpha: u32,
    linear: &[u32; 256],
    gamma: &[u32; 33],
) -> (u8, u8) {
    let scale = SCALES[alpha as usize];
    let avg = |ch: usize| {
        let sum = p0[3] * linear[p0[ch] as usize]
            + p1[3] * linear[p1[ch] as usize]
            + p2[3] * linear[p2[ch] as usize]
            + p3[3] * linear[p3[ch] as usize];
        gamma_of((sum * scale) >> 17, gamma)
    };
    chroma_uv(avg(0), avg(1), avg(2))
}

impl Planes {
    pub fn new(width: usize, height: usize, rgba: &[u8], workers: usize) -> Self {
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
            planes.convert::<true>(pixels, workers);
        } else {
            planes.alpha = pixels.iter().map(|p| p[3]).collect();
            planes.convert::<false>(pixels, workers);
            planes.flatten()
        }
        planes
    }

    fn convert<const OPAQUE: bool>(&mut self, rgba: &[[u8; 4]], workers: usize) {
        let width = self.width;
        let cw = width.div_ceil(2);
        let linear = &*LINEAR;
        let gamma = &*GAMMA;
        let [u, v] = &mut self.chroma;
        let workers = workers.min(rgba.len() >> 17).max(1);
        let rows = rgba.chunks(2 * width).zip(self.luma.chunks_mut(2 * width));
        let rows = rows.zip(u.chunks_exact_mut(cw).zip(v.chunks_exact_mut(cw)));
        share::each(workers, rows, |((src, luma_rows), (u, v))| {
            let (top, bottom) = src.split_at(width);
            let has_bottom = !bottom.is_empty();
            let bottom = if has_bottom { bottom } else { top };
            let (y0, y1) = luma_rows.split_at_mut(width);
            let pairs = width / 2;
            let (top_pairs, _) = top.as_chunks::<2>();
            let (bot_pairs, _) = bottom.as_chunks::<2>();
            let (y0_pairs, _) = y0.as_chunks_mut::<2>();
            if has_bottom {
                let (y1_pairs, _) = y1.as_chunks_mut::<2>();
                for (((((&[t0, t1], &[b0, b1]), y0p), y1p), u_out), v_out) in
                    top_pairs.iter().zip(bot_pairs).zip(y0_pairs).zip(y1_pairs).zip(&mut u[..pairs]).zip(&mut v[..pairs])
                {
                    if OPAQUE || (t0[3] & t1[3] & b0[3] & b1[3]) == 255 || (t0[3] | t1[3] | b0[3] | b1[3]) == 0 {
                        let [p0, p1, p2, p3] = [t0, t1, b0, b1].map(|p| p.map(u32::from));
                        *y0p = [luma(p0), luma(p1)];
                        *y1p = [luma(p2), luma(p3)];
                        (*u_out, *v_out) = block_unweighted(p0, p1, p2, p3, linear, gamma);
                    } else {
                        let [p0, p1, p2, p3] = [t0, t1, b0, b1].map(straight::<false>);
                        *y0p = [luma(p0), luma(p1)];
                        *y1p = [luma(p2), luma(p3)];
                        let alpha = p0[3] + p1[3] + p2[3] + p3[3];
                        (*u_out, *v_out) = block_weighted(p0, p1, p2, p3, alpha, linear, gamma);
                    }
                }
            } else {
                for (((&[t0, t1], y0p), u_out), v_out) in
                    top_pairs.iter().zip(y0_pairs).zip(&mut u[..pairs]).zip(&mut v[..pairs])
                {
                    let [p0, p1] = [straight::<OPAQUE>(t0), straight::<OPAQUE>(t1)];
                    *y0p = [luma(p0), luma(p1)];
                    let alpha = (p0[3] + p1[3]) * 2;
                    (*u_out, *v_out) = if !OPAQUE && alpha != 0 && alpha != 1020 {
                        block_weighted(p0, p1, p0, p1, alpha, linear, gamma)
                    } else {
                        block_unweighted(p0, p1, p0, p1, linear, gamma)
                    };
                }
            }
            if pairs < cw {
                let x = width - 1;
                let [p0, p2] = [straight::<OPAQUE>(top[x]), straight::<OPAQUE>(bottom[x])];
                y0[x] = luma(p0);
                if has_bottom {
                    y1[x] = luma(p2);
                }
                let alpha = (p0[3] + p2[3]) * 2;
                (u[pairs], v[pairs]) = if !OPAQUE && alpha != 0 && alpha != 1020 {
                    block_weighted(p0, p0, p2, p2, alpha, linear, gamma)
                } else {
                    block_unweighted(p0, p0, p2, p2, linear, gamma)
                };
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
                let mut scan = true;
                if len == 8 {
                    let (mut all_zero, mut all_nonzero) = (true, true);
                    for row in rows.clone() {
                        let a = u64::from_ne_bytes(self.alpha[row..row + 8].try_into().unwrap());
                        all_zero &= a == 0;
                        all_nonzero &= (a.wrapping_sub(0x0101_0101_0101_0101) & !a & 0x8080_8080_8080_8080) == 0;
                        if !all_zero && !all_nonzero {
                            break;
                        }
                    }
                    if all_zero || all_nonzero {
                        count = if all_nonzero { len * h } else { 0 };
                        scan = false;
                    }
                }
                if scan {
                    for row in rows.clone() {
                        for i in row..row + len {
                            if self.alpha[i] != 0 {
                                sum += u32::from(self.luma[i]);
                                count += 1
                            }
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

    #[test]
    fn scales_match_integer_division() {
        for alpha in 1..1020u32 {
            assert_eq!(SCALES[alpha as usize], (1u32 << 19) / alpha);
        }
    }

    #[test]
    fn flatten_handles_zero_nonzero_and_mixed_blocks() {
        let mut rgba = Vec::new();
        let (w, h) = (17usize, 11usize);
        for y in 0..h {
            for x in 0..w {
                let a = if x < 8 && y < 8 {
                    0
                } else if x >= 8 && y < 8 {
                    255
                } else if (x + y) % 3 == 0 {
                    0
                } else {
                    128
                };
                rgba.extend_from_slice(&[80u8.min(a), 100u8.min(a), 120u8.min(a), a]);
            }
        }
        let fast = Planes::new(w, h, &rgba, 1);
        let mut ref_planes = Planes {
            width: w,
            height: h,
            luma: vec![0; w * h],
            chroma: array::from_fn(|_| vec![0; w.div_ceil(2) * h.div_ceil(2)]),
            alpha: rgba.as_chunks::<4>().0.iter().map(|p| p[3]).collect(),
        };
        ref_planes.convert::<false>(rgba.as_chunks::<4>().0, 1);
        for top in (0..h).step_by(8) {
            let mut fill = None;
            let bh = (h - top).min(8);
            for left in (0..w).step_by(8) {
                let len = (w - left).min(8);
                let rows = (top..top + bh).map(|y| y * w + left);
                let (mut sum, mut count) = (0u32, 0usize);
                for row in rows.clone() {
                    for i in row..row + len {
                        if ref_planes.alpha[i] != 0 {
                            sum += u32::from(ref_planes.luma[i]);
                            count += 1;
                        }
                    }
                }
                if count > 0 {
                    fill = None;
                    if count != len * bh {
                        let mean = (sum / count as u32) as u8;
                        for row in rows {
                            for i in row..row + len {
                                if ref_planes.alpha[i] == 0 {
                                    ref_planes.luma[i] = mean;
                                }
                            }
                        }
                    }
                } else if bh == 8 && len == 8 {
                    let cw = w.div_ceil(2);
                    let start = top / 2 * cw + left / 2;
                    let (y, u, v) = *fill.get_or_insert((
                        ref_planes.luma[top * w + left],
                        ref_planes.chroma[0][start],
                        ref_planes.chroma[1][start],
                    ));
                    for row in rows {
                        ref_planes.luma[row..row + 8].fill(y);
                    }
                    for row in (start..start + 4 * cw).step_by(cw) {
                        ref_planes.chroma[0][row..row + 4].fill(u);
                        ref_planes.chroma[1][row..row + 4].fill(v);
                    }
                }
            }
        }
        assert_eq!(fast.luma, ref_planes.luma);
        assert_eq!(fast.chroma, ref_planes.chroma);
        assert_eq!(fast.alpha, ref_planes.alpha);
    }
}
