use std::ops::{Add, Mul, Sub};

const SIGN: u64 = u64::MAX >> 1;

#[derive(Clone, Copy, Debug)]
pub struct Field([u64; 4]);

impl Field {
    pub const ZERO: Self = Self([0; 4]);
    pub const ONE: Self = Self([1, 0, 0, 0]);

    pub const fn small(value: u32) -> Self {
        Self([value as u64, 0, 0, 0])
    }

    pub fn new(words: [u64; 4]) -> Self {
        Self([words[0], words[1], words[2], words[3] & SIGN])
    }

    pub fn words(self) -> [u64; 4] {
        let [w0, w1, w2, w3] = self.0;
        let top = w3 >> 63;
        let (w0, c) = w0.carrying_add(top * 19, false);
        let (w1, c) = w1.carrying_add(0, c);
        let (w2, c) = w2.carrying_add(0, c);
        let (w3, _) = (w3 & SIGN).carrying_add(0, c);
        let (r0, c) = w0.carrying_add(19, false);
        let (r1, c) = w1.carrying_add(0, c);
        let (r2, c) = w2.carrying_add(0, c);
        let (r3, _) = w3.carrying_add(0, c);
        let mask = (r3 >> 63).wrapping_neg();
        let r3 = r3 & SIGN;
        [
            w0 ^ ((w0 ^ r0) & mask),
            w1 ^ ((w1 ^ r1) & mask),
            w2 ^ ((w2 ^ r2) & mask),
            w3 ^ ((w3 ^ r3) & mask),
        ]
    }

    pub fn is_odd(self) -> bool {
        self.words()[0] & 1 == 1
    }

    pub fn inverse(self) -> Self {
        let (long, short) = self.powers();
        long.squared_times(5) * short
    }

    pub fn fourth_root(self) -> Self {
        self.powers().0.squared_times(2) * self
    }

    fn powers(self) -> (Self, Self) {
        let two = self.squared();
        let nine = two.squared_times(2) * self;
        let eleven = nine * two;
        let ones5 = eleven.squared() * nine;
        let ones10 = ones5.squared_times(5) * ones5;
        let ones20 = ones10.squared_times(10) * ones10;
        let ones40 = ones20.squared_times(20) * ones20;
        let ones50 = ones40.squared_times(10) * ones10;
        let ones100 = ones50.squared_times(50) * ones50;
        let ones200 = ones100.squared_times(100) * ones100;
        (ones200.squared_times(50) * ones50, eleven)
    }

    pub fn squared_times(self, count: usize) -> Self {
        (0..count).fold(self, |value, _| value.squared())
    }

    #[inline(always)]
    fn reduce(lo: [u64; 4], hi: [u64; 4]) -> Self {
        let (o0, carry) = hi[0].carrying_mul_add(38, lo[0], 0);
        let (o1, carry) = hi[1].carrying_mul_add(38, lo[1], carry);
        let (o2, carry) = hi[2].carrying_mul_add(38, lo[2], carry);
        let (o3, carry) = hi[3].carrying_mul_add(38, lo[3], carry);
        let (w0, c) = o0.carrying_add(carry * 38, false);
        let (w1, c) = o1.carrying_add(0, c);
        let (w2, c) = o2.carrying_add(0, c);
        let (w3, c) = o3.carrying_add(0, c);
        Self([w0 + u64::from(c) * 38, w1, w2, w3])
    }

    #[inline(always)]
    pub fn squared(self) -> Self {
        let [a0, a1, a2, a3] = self.0;
        let (t1, c) = a0.carrying_mul_add(a1, 0, 0);
        let (t2, c) = a0.carrying_mul_add(a2, 0, c);
        let (t3, t4) = a0.carrying_mul_add(a3, 0, c);
        let (t3, c) = a1.carrying_mul_add(a2, t3, 0);
        let (t4, t5) = a1.carrying_mul_add(a3, t4, c);
        let (t5, t6) = a2.carrying_mul_add(a3, t5, 0);
        let t7 = t6 >> 63;
        let t6 = (t6 << 1) | (t5 >> 63);
        let t5 = (t5 << 1) | (t4 >> 63);
        let t4 = (t4 << 1) | (t3 >> 63);
        let t3 = (t3 << 1) | (t2 >> 63);
        let t2 = (t2 << 1) | (t1 >> 63);
        let t1 = t1 << 1;
        let (d0, d1) = a0.carrying_mul_add(a0, 0, 0);
        let (t1, c) = t1.carrying_add(d1, false);
        let (d2, d3) = a1.carrying_mul_add(a1, 0, 0);
        let (t2, c) = t2.carrying_add(d2, c);
        let (t3, c) = t3.carrying_add(d3, c);
        let (d4, d5) = a2.carrying_mul_add(a2, 0, 0);
        let (t4, c) = t4.carrying_add(d4, c);
        let (t5, c) = t5.carrying_add(d5, c);
        let (d6, d7) = a3.carrying_mul_add(a3, 0, 0);
        let (t6, c) = t6.carrying_add(d6, c);
        let (t7, _) = t7.carrying_add(d7, c);
        Self::reduce([d0, t1, t2, t3], [t4, t5, t6, t7])
    }

    #[inline(always)]
    fn add_mul_121665(self, factor: Self) -> Self {
        let [a0, a1, a2, a3] = self.0;
        let [f0, f1, f2, f3] = factor.0;
        let (o0, carry) = f0.carrying_mul_add(121_665, a0, 0);
        let (o1, carry) = f1.carrying_mul_add(121_665, a1, carry);
        let (o2, carry) = f2.carrying_mul_add(121_665, a2, carry);
        let (o3, carry) = f3.carrying_mul_add(121_665, a3, carry);
        let (w0, c) = o0.carrying_add(carry * 38, false);
        let (w1, c) = o1.carrying_add(0, c);
        let (w2, c) = o2.carrying_add(0, c);
        let (w3, c) = o3.carrying_add(0, c);
        Self([w0 + u64::from(c) * 38, w1, w2, w3])
    }

    #[inline(always)]
    pub fn replace(&mut self, other: &Self, mask: u64) {
        for (own, other) in self.0.iter_mut().zip(other.0) {
            *own ^= (*own ^ other) & mask;
        }
    }

    #[inline(always)]
    pub fn plus(self, other: Self) -> Self {
        let (w0, c) = self.0[0].carrying_add(other.0[0], false);
        let (w1, c) = self.0[1].carrying_add(other.0[1], c);
        let (w2, c) = self.0[2].carrying_add(other.0[2], c);
        let (w3, c) = self.0[3].carrying_add(other.0[3], c);
        let (w0, c) = w0.carrying_add(u64::from(c) * 38, false);
        let (w1, c) = w1.carrying_add(0, c);
        let (w2, c) = w2.carrying_add(0, c);
        let (w3, c) = w3.carrying_add(0, c);
        Self([w0 + u64::from(c) * 38, w1, w2, w3])
    }

    #[inline(always)]
    pub fn minus(self, other: Self) -> Self {
        let (w0, b) = self.0[0].borrowing_sub(other.0[0], false);
        let (w1, b) = self.0[1].borrowing_sub(other.0[1], b);
        let (w2, b) = self.0[2].borrowing_sub(other.0[2], b);
        let (w3, b) = self.0[3].borrowing_sub(other.0[3], b);
        let (w0, b) = w0.borrowing_sub(u64::from(b) * 38, false);
        let (w1, b) = w1.borrowing_sub(0, b);
        let (w2, b) = w2.borrowing_sub(0, b);
        let (w3, b) = w3.borrowing_sub(0, b);
        Self([w0 - u64::from(b) * 38, w1, w2, w3])
    }
}

impl PartialEq for Field {
    fn eq(&self, other: &Self) -> bool {
        self.words() == other.words()
    }
}

impl Add for Field {
    type Output = Self;

    #[inline(always)]
    fn add(self, other: Self) -> Self {
        self.plus(other)
    }
}

impl Sub for Field {
    type Output = Self;

    #[inline(always)]
    fn sub(self, other: Self) -> Self {
        self.minus(other)
    }
}

impl Mul for Field {
    type Output = Self;

    #[inline(always)]
    fn mul(self, other: Self) -> Self {
        let [a0, a1, a2, a3] = self.0;
        let [b0, b1, b2, b3] = other.0;
        let (t0, c) = a0.carrying_mul_add(b0, 0, 0);
        let (t1, c) = a0.carrying_mul_add(b1, 0, c);
        let (t2, c) = a0.carrying_mul_add(b2, 0, c);
        let (t3, t4) = a0.carrying_mul_add(b3, 0, c);
        let (t1, c) = a1.carrying_mul_add(b0, t1, 0);
        let (t2, c) = a1.carrying_mul_add(b1, t2, c);
        let (t3, c) = a1.carrying_mul_add(b2, t3, c);
        let (t4, t5) = a1.carrying_mul_add(b3, t4, c);
        let (t2, c) = a2.carrying_mul_add(b0, t2, 0);
        let (t3, c) = a2.carrying_mul_add(b1, t3, c);
        let (t4, c) = a2.carrying_mul_add(b2, t4, c);
        let (t5, t6) = a2.carrying_mul_add(b3, t5, c);
        let (t3, c) = a3.carrying_mul_add(b0, t3, 0);
        let (t4, c) = a3.carrying_mul_add(b1, t4, c);
        let (t5, c) = a3.carrying_mul_add(b2, t5, c);
        let (t6, t7) = a3.carrying_mul_add(b3, t6, c);
        Self::reduce([t0, t1, t2, t3], [t4, t5, t6, t7])
    }
}

pub fn montgomery_multiple(u: Field, secret: &[u64; 4]) -> Field {
    let (mut x, mut z, mut next_x, mut next_z) = (Field::ONE, Field::ZERO, u, Field::ONE);
    let mut swapped = 0;
    for bit in (0..255).rev() {
        let digit = secret[bit / 64] >> (bit % 64) & 1;
        swap(&mut x, &mut next_x, swapped ^ digit);
        swap(&mut z, &mut next_z, swapped ^ digit);
        swapped = digit;
        let (sum, difference) = (x.plus(z), x.minus(z));
        let first = sum * next_x.minus(next_z);
        let second = difference * next_x.plus(next_z);
        next_x = first.plus(second).squared();
        next_z = u * first.minus(second).squared();
        let (sum, difference) = (sum.squared(), difference.squared());
        let product = sum.minus(difference);
        x = sum * difference;
        z = product * sum.add_mul_121665(product);
    }
    swap(&mut x, &mut next_x, swapped);
    swap(&mut z, &mut next_z, swapped);
    x * z.inverse()
}

#[inline(always)]
fn swap(left: &mut Field, right: &mut Field, digit: u64) {
    let mask = std::hint::black_box(digit.wrapping_neg());
    let before = *left;
    left.replace(right, mask);
    right.replace(&before, mask);
}

#[cfg(test)]
mod tests {
    use super::{Field, SIGN};

    #[test]
    fn redundant_limb_edges_reduce_and_wrap_exact() {
        let p = [u64::MAX - 18, u64::MAX, u64::MAX, SIGN];
        let edges = [
            [0; 4],
            [1, 0, 0, 0],
            [19, 0, 0, 0],
            [37, 0, 0, 0],
            [38, 0, 0, 0],
            [u64::MAX - 19, u64::MAX, u64::MAX, SIGN],
            p,
            [u64::MAX - 17, u64::MAX, u64::MAX, SIGN],
            [0, 0, 0, 1 << 63],
            [u64::MAX - 38, u64::MAX, u64::MAX, u64::MAX],
            [u64::MAX - 37, u64::MAX, u64::MAX, u64::MAX],
            [u64::MAX - 36, u64::MAX, u64::MAX, u64::MAX],
            [u64::MAX - 19, u64::MAX, u64::MAX, u64::MAX],
            [u64::MAX - 1, u64::MAX, u64::MAX, u64::MAX],
            [u64::MAX; 4],
        ];
        assert_eq!(Field(p).words(), [0; 4]);
        assert_eq!(Field([u64::MAX - 37, u64::MAX, u64::MAX, u64::MAX]).words(), [0; 4]);
        assert_eq!(Field([u64::MAX; 4]).words(), [37, 0, 0, 0]);
        assert_eq!(Field([0, 0, 0, 1 << 63]).words(), [19, 0, 0, 0]);
        assert_eq!(Field([u64::MAX - 19, u64::MAX, u64::MAX, SIGN]).words(), [u64::MAX - 19, u64::MAX, u64::MAX, SIGN]);
        let a24 = Field::small(121_665);
        for &a in &edges {
            let fa = Field(a);
            assert_eq!(fa.squared(), fa * fa);
            assert_eq!(Field::reduce([0; 4], a), fa * Field::small(38));
            assert_eq!(fa.words()[3] >> 63, 0);
            for &b in &edges {
                let fb = Field(b);
                let sum = fa.plus(fb);
                let diff = fa.minus(fb);
                assert_eq!(sum.minus(fb), fa);
                assert_eq!(diff.plus(fb), fa);
                assert_eq!(fa.add_mul_121665(fb), fa + a24 * fb);
                assert_eq!((fa * fb).words(), (Field(fa.words()) * Field(fb.words())).words());
            }
        }
    }
}
