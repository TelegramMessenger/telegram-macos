use super::{Block, Levels, Quantizer};
use std::array;

#[derive(Clone, Copy)]
pub struct Batch<const N: usize>(pub [[[i16; N]; 4]; 4]);

#[inline(always)]
fn high(a: i16, b: i16) -> i16 {
    ((i32::from(a) * i32::from(b)) >> 16) as i16
}

#[inline(always)]
fn divide(value: u16, inverse: u16, bias: u16) -> i16 {
    let product = u32::from(value) * u32::from(inverse);
    let hi = (product >> 16) as u16;
    let carry = u16::from((product as u16) > !bias);
    ((hi + carry) >> 1) as i16
}

#[inline(always)]
fn horizontal(x: i16, y: i16, bias: i16) -> i16 {
    let high = high(x << 6, 10704) + high(y << 6, 4434);
    let low = (x.wrapping_mul(5352) & 511) + (y.wrapping_mul(2217) & 511) + bias;
    high + (low >> 9)
}

#[inline(always)]
fn vertical(x: i16, y: i16, bias: u16) -> i16 {
    let high = high(x, 5352) + high(y, 2217);
    let low = ((x.wrapping_mul(5352) as u16) >> 3) + ((y.wrapping_mul(2217) as u16) >> 3) + (bias >> 3);
    high + (low >> 13) as i16
}

pub struct Triples<const N: usize> {
    keys: [[u8; N]; 5],
    magnitudes: [u16; N],
}

impl<const N: usize> Triples<N> {
    #[inline(always)]
    pub fn lane(&self, i: usize) -> Option<[u8; 5]> {
        (self.magnitudes[i] < 4).then(|| self.keys.each_ref().map(|r| r[i]))
    }
}

impl<const N: usize> Batch<N> {
    #[inline(always)]
    pub fn from_blocks(blocks: &[Block; N]) -> Self {
        let line = |y: usize, x: usize| array::from_fn(|i| blocks[i].0[y][x] as i16);
        let row = |y| [line(y, 0), line(y, 1), line(y, 2), line(y, 3)];
        Self([row(0), row(1), row(2), row(3)])
    }

    #[inline(always)]
    pub fn splat(block: Block) -> Self {
        Self(array::from_fn(|y| array::from_fn(|x| [block.0[y][x] as i16; N])))
    }

    #[inline(always)]
    pub fn block(&self, i: usize) -> Block {
        Block(array::from_fn(|y| array::from_fn(|x| i32::from(self.0[y][x][i]))))
    }

    #[inline(always)]
    fn transpose(self) -> Self {
        let mut out = self;
        for y in 0..4 {
            for x in 0..4 {
                out.0[y][x].copy_from_slice(&self.0[x][y]);
            }
        }
        out
    }

    #[inline(always)]
    fn pass(mut self, f: impl Fn(i16, i16, i16, i16) -> [i16; 4]) -> Self {
        let [a, b, c, d] = self.0.each_mut().map(|r| r.as_flattened_mut());
        for i in 0..4 * N {
            [a[i], b[i], c[i], d[i]] = f(a[i], b[i], c[i], d[i]);
        }
        self
    }

    #[inline(never)]
    pub fn residual(&self, prediction: &Self) -> Self {
        let mut diff = *self;
        for (a, b) in
            diff.0.as_flattened_mut().as_flattened_mut().iter_mut().zip(prediction.0.as_flattened().as_flattened())
        {
            *a -= *b;
        }
        diff.transpose()
            .pass(|a, b, c, d| {
                let (outer, inner) = (a + d, b + c);
                [
                    (outer + inner) << 3,
                    horizontal(a - d, b - c, 1812),
                    (outer - inner) << 3,
                    horizontal(c - b, a - d, 937),
                ]
            })
            .transpose()
            .pass(|a, b, c, d| {
                let (outer, inner) = (a + d, b + c);
                [
                    (outer + inner + 7) >> 4,
                    vertical(a - d, b - c, 12000) + i16::from(a != d),
                    (outer - inner + 7) >> 4,
                    vertical(c - b, a - d, 51000),
                ]
            })
    }

    #[inline(never)]
    pub fn reconstruct(&mut self, prediction: &Self, source: &Self) -> [i32; N] {
        let inverse = |a: i16, b: i16, c: i16, d: i16| {
            let even = a + c;
            let odd = a - c;
            let low = high(b, -30068) + b - (high(d, 20091) + d);
            let high = high(b, 20091) + b + high(d, -30068) + d;
            [even + high, odd + low, odd - low, even - high]
        };
        *self = self.pass(inverse).transpose().pass(inverse).transpose();
        let out = self;
        for (pixel, &p) in
            out.0.as_flattened_mut().as_flattened_mut().iter_mut().zip(prediction.0.as_flattened().as_flattened())
        {
            *pixel = (p + ((*pixel + 4) >> 3)).clamp(0, 255);
        }
        let mut dist = [0u16; N];
        for (row, orig) in out.0.as_flattened().iter().zip(source.0.as_flattened()) {
            for i in 0..N {
                let d = row[i] - orig[i];
                dist[i] = dist[i].saturating_add(d.wrapping_mul(d) as u16);
            }
        }
        if dist.contains(&u16::MAX) {
            return out.distance(source);
        }
        dist.map(i32::from)
    }

    #[inline(never)]
    fn distance(&self, source: &Self) -> [i32; N] {
        let mut dist = [0i32; N];
        for (row, orig) in self.0.as_flattened().iter().zip(source.0.as_flattened()) {
            for i in 0..N {
                let d = i32::from(row[i] - orig[i]);
                dist[i] += d * d;
            }
        }
        dist
    }

    #[inline(never)]
    pub fn quantize(&mut self, q: &Quantizer, output: &mut [Levels; N]) -> Triples<N> {
        let mut values = [[0i16; N]; 16];
        let mut used = [0u16; N];
        let rows = self.0.as_flattened_mut();
        let quantize = |out: &mut [i16], input: &mut [i16], step: i16, inverse: u16, bias: u16| {
            for (v, level) in input.iter_mut().zip(out) {
                let abs = divide(v.unsigned_abs(), inverse, bias);
                *level = (abs ^ (*v >> 15)) - (*v >> 15);
                *v = *level * step;
            }
        };
        if q.sharpening.0[3][3] != 0 {
            for (row, &sharp) in rows.iter_mut().zip(q.sharpening.0.as_flattened()) {
                for x in row {
                    *x += if *x < 0 { -(sharp as i16) } else { sharp as i16 };
                }
            }
        }
        quantize(&mut values[0], &mut rows[0], q.first as i16, q.inverse.0[0][0] as u16, q.bias.0[0][0] as u16);
        quantize(
            values[1..].as_flattened_mut(),
            rows[1..].as_flattened_mut(),
            q.others as i16,
            q.inverse.0[0][1] as u16,
            q.bias.0[0][1] as u16,
        );
        const SCAN: [usize; 16] = [0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15];
        const PLACES: [usize; 16] = {
            let mut index = [0; 16];
            let mut i = 0;
            while i < 16 {
                index[SCAN[i]] = i;
                i += 1;
            }
            index
        };
        for (row, pos) in values.iter().zip(PLACES) {
            for (slot, &level) in used.iter_mut().zip(row) {
                *slot |= u16::from(level != 0) << pos;
            }
        }
        for (i, dest) in output.iter_mut().enumerate() {
            *dest = Levels { values: array::from_fn(|p| values[SCAN[p]][i]), used: used[i] };
        }
        let mut groups = Triples { keys: [[0; N]; 5], magnitudes: [0; N] };
        let mut prior = values[0].map(|v| v.unsigned_abs().min(2));
        for group in 0..5 {
            let [a, b, c] = array::from_fn(|i| values[SCAN[group * 3 + i + 1]]);
            for lane in 0..N {
                let (a, b, c) = (a[lane].unsigned_abs(), b[lane].unsigned_abs(), c[lane].unsigned_abs());
                groups.keys[group][lane] = (prior[lane] | (a << 2) | (b << 4) | (c << 6)) as u8;
                groups.magnitudes[lane] |= a | b | c;
                prior[lane] = c;
            }
        }
        groups
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tables::{AC_STEPS, DC_STEPS};

    #[test]
    fn product_halves_match_wide_rounding() {
        for step in 4..=284 {
            let inverse = ((1 << 17) / step) as u16;
            for bias in [96, 110, 115] {
                for value in 0..=4095u16 {
                    let wide = (u32::from(value) * u32::from(inverse) + (bias << 9)) >> 17;
                    assert_eq!(divide(value, inverse, (bias << 9) as u16), wide as i16);
                }
            }
        }
        for x in -510..=510i16 {
            for y in -510..=510i16 {
                let sum = i32::from(x) * 5352 + i32::from(y) * 2217;
                for bias in [1812, 937] {
                    assert_eq!(horizontal(x, y, bias), ((sum + i32::from(bias)) >> 9) as i16);
                }
            }
        }
        for x in i16::MIN..=i16::MAX {
            for y in [i16::MIN, -16320, -1, 0, 1, 16320, i16::MAX, x.wrapping_mul(31)] {
                let sum = i32::from(x) * 5352 + i32::from(y) * 2217;
                for bias in [12000, 51000] {
                    assert_eq!(vertical(x, y, bias), ((sum + i32::from(bias)) >> 16) as i16);
                }
            }
        }
    }

    #[test]
    fn large_pixel_errors_use_the_full_distance() {
        let source = Batch::from_blocks(&[Block::solid(255), Block::solid(4)]);
        let prediction = Batch::splat(Block::solid(0));
        let mut difference = prediction;
        assert_eq!(difference.reconstruct(&prediction, &source), [16 * 255 * 255, 16 * 4 * 4]);
    }

    #[test]
    fn batch_matches_scalar_at_every_step() {
        let mut state = 245173u32;
        for step in 0..128 {
            let q = Quantizer::new(DC_STEPS[step].into(), AC_STEPS[step].into(), [96, 110], true);
            let mut sample = || {
                array::from_fn::<_, 10, _>(|lane| {
                    Block(array::from_fn(|_| {
                        array::from_fn(|_| {
                            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                            if lane < 5 { (state >> 31) as i32 * 255 } else { (state >> 24) as i32 }
                        })
                    }))
                })
            };
            let (source, prediction) = (sample(), sample());
            let input = Batch::from_blocks(&source);
            let predictors = Batch::from_blocks(&prediction);
            let mut coeffs = input.residual(&predictors);
            let original = coeffs;
            let mut levels = [Levels::default(); 10];
            let triples = coeffs.quantize(&q, &mut levels);
            let mut blocks = coeffs;
            let distances = blocks.reconstruct(&predictors, &input);
            for i in 0..10 {
                let forward = source[i].residual(prediction[i]);
                assert!(original.block(i) == forward);
                let (expected, restored) = q.quantize(forward);
                assert_eq!(levels[i].values, expected.values);
                assert_eq!(levels[i].used, expected.used);
                let small = expected.values[1..].iter().all(|v| v.unsigned_abs() < 4);
                assert_eq!(triples.lane(i).is_some(), small);
                if let Some(keys) = triples.lane(i) {
                    for (group, key) in keys.into_iter().enumerate() {
                        for place in 0..4 {
                            let v = expected.values[group * 3 + place].unsigned_abs();
                            let magnitude = if group == 0 && place == 0 { v.min(2) } else { v };
                            assert_eq!((key >> (place * 2)) & 3, magnitude as u8);
                        }
                    }
                }
                assert!(coeffs.block(i) == restored);
                let output = restored.reconstruct(prediction[i]);
                assert!(blocks.block(i) == output);
                assert_eq!(i64::from(distances[i]), source[i].distance(output));
            }
        }
    }
}
