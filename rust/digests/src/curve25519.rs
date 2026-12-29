use std::ops::{Add, Mul, Sub};

const LIMB: u64 = (1 << 51) - 1;

#[derive(Clone, Copy, Debug)]
pub struct Field([u64; 5]);

impl Field {
    pub const ZERO: Self = Self([0; 5]);
    pub const ONE: Self = Self([1, 0, 0, 0, 0]);

    pub const fn small(value: u32) -> Self {
        Self([value as u64, 0, 0, 0, 0])
    }

    pub fn new(words: [u64; 4]) -> Self {
        let [a, b, c, d] = words;
        Self([
            a & LIMB,
            (a >> 51 | b << 13) & LIMB,
            (b >> 38 | c << 26) & LIMB,
            (c >> 25 | d << 39) & LIMB,
            d >> 12 & LIMB,
        ])
    }

    pub fn words(self) -> [u64; 4] {
        let wraps = self.0.iter().fold(19, |carry, limb| (carry + limb) >> 51);
        let mut limbs = self.0;
        limbs[0] += wraps * 19;
        for index in 1..5 {
            limbs[index] += limbs[index - 1] >> 51;
        }
        let [a, b, c, d, e] = limbs.map(|limb| limb & LIMB);
        [a | b << 51, b >> 13 | c << 38, c >> 26 | d << 25, d >> 39 | e << 12]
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

    pub fn squared(self) -> Self {
        let [a, b, c, d, e] = self.0;
        let (twice_a, twice_b, twice_c, d19, e19) = (a * 2, b * 2, c * 2, d * 19, e * 19);
        Self::folded([
            wide(a, a) + wide(twice_b, e19) + wide(twice_c, d19),
            wide(twice_a, b) + wide(twice_c, e19) + wide(d, d19),
            wide(twice_a, c) + wide(b, b) + wide(d * 2, e19),
            wide(twice_a, d) + wide(twice_b, c) + wide(e, e19),
            wide(twice_a, e) + wide(twice_b, d) + wide(c, c),
        ])
    }

    fn folded(columns: [u128; 5]) -> Self {
        let (mut limbs, mut carry) = ([0; 5], 0);
        for (limb, column) in limbs.iter_mut().zip(columns) {
            let sum = column + u128::from(carry);
            *limb = sum as u64 & LIMB;
            carry = (sum >> 51) as u64;
        }
        limbs[0] += carry * 19;
        limbs[1] += limbs[0] >> 51;
        limbs[0] &= LIMB;
        Self(limbs)
    }

    fn carried(mut limbs: [u64; 5]) -> Self {
        for index in 1..5 {
            limbs[index] += limbs[index - 1] >> 51;
            limbs[index - 1] &= LIMB;
        }
        limbs[0] += (limbs[4] >> 51) * 19;
        limbs[4] &= LIMB;
        Self(limbs)
    }

    pub fn replace(&mut self, other: &Self, mask: u64) {
        for (own, other) in self.0.iter_mut().zip(other.0) {
            *own ^= (*own ^ other) & mask;
        }
    }

    pub fn plus(self, other: Self) -> Self {
        let mut limbs = self.0;
        for (limb, other) in limbs.iter_mut().zip(other.0) {
            *limb += other;
        }
        Self(limbs)
    }

    pub fn minus(self, other: Self) -> Self {
        let mut limbs = self.0;
        for (index, (limb, other)) in limbs.iter_mut().zip(other.0).enumerate() {
            *limb += LIMB * 2 - if index == 0 { 36 } else { 0 } - other;
        }
        Self(limbs)
    }
}

#[inline(always)]
fn wide(left: u64, right: u64) -> u128 {
    u128::from(left) * u128::from(right)
}

impl PartialEq for Field {
    fn eq(&self, other: &Self) -> bool {
        self.words() == other.words()
    }
}

impl Add for Field {
    type Output = Self;

    fn add(self, other: Self) -> Self {
        Self::carried(self.plus(other).0)
    }
}

impl Sub for Field {
    type Output = Self;

    fn sub(self, other: Self) -> Self {
        Self::carried(self.minus(other).0)
    }
}

impl Mul for Field {
    type Output = Self;

    fn mul(self, other: Self) -> Self {
        let ([a, b, c, d, e], [v, w, x, y, z]) = (self.0, other.0);
        let (w19, x19, y19, z19) = (w * 19, x * 19, y * 19, z * 19);
        Self::folded([
            wide(a, v) + wide(b, z19) + wide(c, y19) + wide(d, x19) + wide(e, w19),
            wide(a, w) + wide(b, v) + wide(c, z19) + wide(d, y19) + wide(e, x19),
            wide(a, x) + wide(b, w) + wide(c, v) + wide(d, z19) + wide(e, y19),
            wide(a, y) + wide(b, x) + wide(c, w) + wide(d, v) + wide(e, z19),
            wide(a, z) + wide(b, y) + wide(c, x) + wide(d, w) + wide(e, v),
        ])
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
        let product = sum - difference;
        x = sum * difference;
        z = product * sum.plus(Field::small(121_665) * product);
    }
    swap(&mut x, &mut next_x, swapped);
    swap(&mut z, &mut next_z, swapped);
    x * z.inverse()
}

fn swap(left: &mut Field, right: &mut Field, digit: u64) {
    let mask = std::hint::black_box(digit.wrapping_neg());
    let before = *left;
    left.replace(right, mask);
    right.replace(&before, mask);
}
