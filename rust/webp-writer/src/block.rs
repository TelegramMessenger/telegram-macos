pub mod batch;
use std::array;

pub type Row = [i32; 4];

#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub struct Block(pub [Row; 4]);

impl Block {
    #[inline]
    pub fn solid(value: i32) -> Self {
        Self([[value; 4]; 4])
    }

    #[inline]
    pub fn transpose(self) -> Self {
        Self(array::from_fn(|i| self.0.map(|row| row[i])))
    }

    #[inline]
    pub fn right(self) -> Row {
        self.0.map(|row| row[3])
    }

    #[inline(always)]
    fn zip(self, other: Self, f: impl Fn(i32, i32) -> i32) -> Self {
        Self(array::from_fn(|y| array::from_fn(|x| f(self.0[y][x], other.0[y][x]))))
    }

    #[inline]
    #[cfg(test)]
    pub fn distance(self, other: Self) -> i64 {
        let squares = self.zip(other, |a, b| (a - b) * (a - b));
        i64::from(squares.0.into_iter().flatten().sum::<i32>())
    }

    #[inline(always)]
    fn columns(self, f: impl Fn(Row) -> Row) -> Self {
        let mut result = Self::default();
        for x in 0..4 {
            let row = f([self.0[0][x], self.0[1][x], self.0[2][x], self.0[3][x]]);
            for (target, value) in result.0.iter_mut().zip(row) {
                target[x] = value;
            }
        }
        result
    }

    #[inline(always)]
    #[cfg(test)]
    pub fn residual(self, prediction: Self) -> Self {
        self.zip(prediction, |a, b| a - b)
            .transpose()
            .columns(|[a, b, c, d]| {
                let (outer, inner) = (a + d, b + c);
                let (tilt, turn) = ((b - c) * 2217 + (a - d) * 5352, (a - d) * 2217 - (b - c) * 5352);
                [(outer + inner) << 3, (tilt + 1812) >> 9, (outer - inner) << 3, (turn + 937) >> 9]
            })
            .transpose()
            .columns(|[a, b, c, d]| {
                let (outer, inner) = (a + d, b + c);
                let second = ((b - c) * 2217 + (a - d) * 5352 + 12000) >> 16;
                let fourth = ((a - d) * 2217 - (b - c) * 5352 + 51000) >> 16;
                [(outer + inner + 7) >> 4, second + i32::from(a != d), (outer - inner + 7) >> 4, fourth]
            })
    }

    #[inline(always)]
    #[cfg(test)]
    pub fn reconstruct(self, prediction: Self) -> Self {
        let pass = |block: Self, rounding: i32| {
            block
                .columns(|[a, b, c, d]| {
                    let even = a + rounding + c;
                    let odd = a + rounding - c;
                    let wide = |v: i32| ((v * 20091) >> 16) + v;
                    let narrow = |v: i32| (v * 35468) >> 16;
                    let low = narrow(b) - wide(d);
                    let high = wide(b) + narrow(d);
                    [even + high, odd + low, odd - low, even - high]
                })
                .transpose()
        };
        pass(pass(self, 0), 4).zip(prediction, |a, b| (b + (a >> 3)).clamp(0, 255))
    }

    #[inline(always)]
    fn hadamard(self) -> Self {
        let pass = |[a, b, c, d]: Row| [a + b + c + d, a + b - c - d, a - b - c + d, a - b + c - d];
        self.columns(pass).transpose().columns(pass).transpose()
    }

    #[inline]
    pub fn averages(self) -> Self {
        Self(self.hadamard().0.map(|row| row.map(|v| v >> 1)))
    }

    #[inline]
    pub fn restore_averages(self) -> Self {
        Self(self.hadamard().0.map(|row| row.map(|v| (v + 3) >> 3)))
    }

    #[inline(always)]
    pub fn texture(self) -> i64 {
        const WEIGHTS: Block = Block([[38, 32, 20, 9], [32, 28, 17, 7], [20, 17, 10, 4], [9, 7, 4, 2]]);
        let weighted = self.hadamard().zip(WEIGHTS, |a, b| a.abs() * b);
        i64::from(weighted.0.into_iter().flatten().sum::<i32>())
    }
}

#[derive(Clone, Copy, Default)]
pub struct Levels {
    pub values: [i16; 16],
    pub used: u16,
}

impl Levels {
    #[inline(always)]
    pub fn new(block: Block) -> Self {
        let [a, b, c, d] = block.0;
        let values = [a[0], a[1], b[0], c[0], b[1], a[2], a[3], b[2], c[1], d[0], d[1], c[2], b[3], c[3], d[2], d[3]]
            .map(|v| v as i16);
        let places = [[0, 1, 5, 6], [2, 4, 7, 12], [3, 8, 11, 13], [9, 10, 14, 15]];
        let mut used = 0;
        for (row, bits) in block.0.into_iter().zip(places) {
            for (value, bit) in row.into_iter().zip(bits) {
                used |= u16::from(value != 0) << bit;
            }
        }
        Self { values, used }
    }

    #[inline]
    pub fn len(&self) -> usize {
        16 - self.used.leading_zeros() as usize
    }

    #[inline]
    pub fn details(&self) -> u32 {
        (self.used & !1).count_ones()
    }
}

#[derive(Clone, Copy)]
pub struct Quantizer {
    pub first: i32,
    pub others: i32,
    inverse: Block,
    bias: Block,
    sharpening: Block,
}

impl Quantizer {
    pub fn new(first: i32, others: i32, bias: [i32; 2], sharpen: bool) -> Self {
        let mut inverse = Block::solid((1 << 17) / others);
        inverse.0[0][0] = (1 << 17) / first;
        let mut offsets = Block::solid(bias[1] << 9);
        offsets.0[0][0] = bias[0] << 9;
        let sharpening = if sharpen {
            Block(array::from_fn(|y| array::from_fn(|x| ((x + y).min(3) as i32 * 30 * others) >> 11)))
        } else {
            Block::default()
        };
        Self { first, others, inverse, bias: offsets, sharpening }
    }

    pub fn average(&self) -> i64 {
        i64::from((self.first + 15 * self.others + 8) >> 4)
    }

    #[inline(always)]
    pub fn quantize(&self, block: Block) -> (Levels, Block) {
        let magnitude = block.zip(self.sharpening, |v, s| v.abs() + s);
        let scaled = magnitude.zip(self.inverse, |a, b| a * b).zip(self.bias, |v, bias| (v + bias) >> 17);
        let levels = scaled.zip(block, |v, source| if source < 0 { -v } else { v });
        let mut restored = Block(levels.0.map(|row| row.map(|v| v * self.others)));
        restored.0[0][0] = levels.0[0][0] * self.first;
        (Levels::new(levels), restored)
    }

    #[inline]
    pub fn diffuse(&self, value: &mut i32) -> i32 {
        let old = *value;
        let level = (old.abs() * self.inverse.0[0][0] + self.bias.0[0][0]) >> 17;
        *value = level * self.first * old.signum();
        (old - *value) >> 1
    }
}
