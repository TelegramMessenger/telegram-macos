use crate::wipe::wipe;
use std::array::from_fn;
use std::hint::black_box;
use std::ops::{Add, Mul, Sub};
use std::sync::LazyLock;

const PRIME: [u64; 4] = [u64::MAX, 0xffff_ffff, 0, 0xffff_ffff_0000_0001];
const ORDER: [u64; 4] = [0xf3b9_cac2_fc63_2551, 0xbce6_faad_a717_9e84, u64::MAX, 0xffff_ffff_0000_0000];
const SQUARED_RADIX: Field = Field([3, 0xffff_fffb_ffff_ffff, 0xffff_ffff_ffff_fffe, 0x4_ffff_fffd]);
const COEFFICIENT: [u64; 4] =
    [0x3bce_3c3e_27d2_604b, 0x651d_06b0_cc53_b0f6, 0xb3eb_bd55_7698_86bc, 0x5ac6_35d8_aa3a_93e7];
const BASE_X: [u64; 4] = [0xf4a1_3945_d898_c296, 0x7703_7d81_2deb_33a0, 0xf8bc_e6e5_63a4_40f2, 0x6b17_d1f2_e12c_4247];
const BASE_Y: [u64; 4] = [0xcbb6_4068_37bf_51f5, 0x2bce_3357_6b31_5ece, 0x8ee7_eb4a_7c0f_9e16, 0x4fe3_42e2_fe1a_7f9b];

const CHUNKS: usize = 43;
const DIGITS: usize = 32;
const TOP_DIGITS: usize = 16;

static BASE_TABLES: LazyLock<Vec<Affine>> = LazyLock::new(|| {
    let base = Point { x: Field::new(BASE_X), y: Field::new(BASE_Y), z: Field::ONE };
    let steps = std::iter::successors(Some(base), |point| Some(point.doubled_times(6)));
    let bases = affine(&steps.take(CHUNKS).collect::<Vec<_>>());
    let points = bases
        .iter()
        .enumerate()
        .flat_map(|(chunk, base)| multiples(base, if chunk + 1 == CHUNKS { TOP_DIGITS } else { DIGITS }))
        .collect::<Vec<_>>();
    affine(&points)
});

#[derive(Clone, Copy, Debug, PartialEq)]
struct Field([u64; 4]);

impl Field {
    const ZERO: Self = Self([0; 4]);
    const ONE: Self = Self([1, 0xffff_ffff_0000_0000, u64::MAX, 0xffff_fffe]);

    fn new(words: [u64; 4]) -> Self {
        Self(words) * SQUARED_RADIX
    }

    fn read(bytes: &[u8; 32]) -> Option<Self> {
        let words = words(bytes);
        is_below(&words, &PRIME).then(|| Self::new(words))
    }

    fn bytes(self) -> [u8; 32] {
        let words = (self * Self([1, 0, 0, 0])).0;
        from_fn(|index| words[3 - index / 8].to_be_bytes()[index % 8])
    }

    #[inline(always)]
    fn settled(words: [u64; 4], carry: u64) -> Self {
        let mut difference = words;
        let borrow = subtract(&mut difference, &PRIME);
        let keeps = (u64::from(borrow) & !carry).wrapping_neg();
        Self(from_fn(|index| difference[index] ^ (difference[index] ^ words[index]) & keeps))
    }

    #[inline(always)]
    fn masked(self, mask: u64) -> Self {
        Self(self.0.map(|word| word & mask))
    }

    #[inline(always)]
    fn joined(self, other: Self) -> Self {
        Self(from_fn(|index| self.0[index] | other.0[index]))
    }

    #[inline(always)]
    fn selecting(self, other: Self, mask: u64) -> Self {
        Self(from_fn(|index| self.0[index] ^ (self.0[index] ^ other.0[index]) & mask))
    }

    fn is_zero(self) -> u64 {
        zero_mask(crate::full_width_difference(&self.0, &[0; 4]))
    }

    fn doubled(self) -> Self {
        self + self
    }

    fn squared(self) -> Self {
        let [a, b, c, d] = self.0;
        let (w1, carry) = a.carrying_mul(b, 0);
        let (w2, carry) = a.carrying_mul(c, carry);
        let (w3, w4) = a.carrying_mul(d, carry);
        let (w3, carry) = b.carrying_mul(c, w3);
        let (w4, w5) = b.carrying_mul_add(d, w4, carry);
        let (w5, w6) = c.carrying_mul(d, w5);
        let cross = [0, w1, w2, w3, w4, w5, w6, 0];
        let (mut words, mut carry) = ([0; 8], false);
        for (index, own) in self.0.iter().enumerate() {
            let square = own.widening_square();
            for (half, square) in square.into_iter().enumerate() {
                let place = index * 2 + half;
                let below = if place == 0 { 0 } else { cross[place - 1] >> 63 };
                (words[place], carry) = (cross[place] << 1 | below).carrying_add(square, carry);
            }
        }
        let mut low = [words[0], words[1], words[2], words[3], 0];
        for _ in 0..4 {
            fold(&mut low, 0);
        }
        let mut carry = false;
        let high = from_fn(|index| {
            let sum;
            (sum, carry) = low[index].carrying_add(words[index + 4], carry);
            sum
        });
        Self::settled(high, u64::from(carry))
    }

    fn squared_times(self, count: usize) -> Self {
        (0..count).fold(self, |value, _| value.squared())
    }

    fn inverse(self) -> Self {
        let ones2 = self.squared() * self;
        let ones3 = ones2.squared() * self;
        let ones6 = ones3.squared_times(3) * ones3;
        let ones12 = ones6.squared_times(6) * ones6;
        let ones15 = ones12.squared_times(3) * ones3;
        let ones30 = ones15.squared_times(15) * ones15;
        let ones32 = ones30.squared_times(2) * ones2;
        let high = (ones32.squared_times(32) * self).squared_times(128) * ones32;
        ((high.squared_times(32) * ones32).squared_times(30) * ones30).squared_times(2) * self
    }
}

trait WideningSquare {
    fn widening_square(self) -> [u64; 2];
}

impl WideningSquare for u64 {
    #[inline(always)]
    fn widening_square(self) -> [u64; 2] {
        let (low, high) = self.carrying_mul(self, 0);
        [low, high]
    }
}

impl Add for Field {
    type Output = Self;

    #[inline(always)]
    fn add(self, other: Self) -> Self {
        let mut words = self.0;
        let carry = add(&mut words, &other.0);
        Self::settled(words, u64::from(carry))
    }
}

impl Sub for Field {
    type Output = Self;

    #[inline(always)]
    fn sub(self, other: Self) -> Self {
        let mut words = self.0;
        let mask = u64::from(subtract(&mut words, &other.0)).wrapping_neg();
        add(&mut words, &PRIME.map(|word| word & mask));
        Self(words)
    }
}

impl Mul for Field {
    type Output = Self;

    fn mul(self, other: Self) -> Self {
        let mut sum = [0; 5];
        for factor in other.0 {
            let mut carry = 0;
            for (word, own) in sum.iter_mut().zip(self.0) {
                (*word, carry) = own.carrying_mul_add(factor, *word, carry);
            }
            let top;
            (sum[4], top) = sum[4].overflowing_add(carry);
            fold(&mut sum, u64::from(top));
        }
        Self::settled([sum[0], sum[1], sum[2], sum[3]], sum[4])
    }
}

#[inline(always)]
fn fold(words: &mut [u64; 5], top: u64) {
    let [low, ..] = *words;
    let (product, high) = low.carrying_mul(PRIME[3], 0);
    let mut carry = false;
    for (index, term) in [low << 32, low >> 32, product, high].into_iter().enumerate() {
        (words[index], carry) = words[index + 1].carrying_add(term, carry);
    }
    words[4] = top + u64::from(carry);
}

#[inline(always)]
fn add(words: &mut [u64; 4], other: &[u64; 4]) -> bool {
    let mut carry = false;
    for (word, other) in words.iter_mut().zip(other) {
        (*word, carry) = word.carrying_add(*other, carry);
    }
    carry
}

#[inline(always)]
fn subtract(words: &mut [u64; 4], other: &[u64; 4]) -> bool {
    let mut borrow = false;
    for (word, other) in words.iter_mut().zip(other) {
        (*word, borrow) = word.borrowing_sub(*other, borrow);
    }
    borrow
}

fn is_below(words: &[u64; 4], limit: &[u64; 4]) -> bool {
    subtract(&mut words.clone(), limit)
}

fn words(bytes: &[u8; 32]) -> [u64; 4] {
    from_fn(|word| u64::from_be_bytes(from_fn(|byte| bytes[24 - word * 8 + byte])))
}

#[inline(always)]
fn zero_mask(value: u64) -> u64 {
    black_box(((value | value.wrapping_neg()) >> 63).wrapping_sub(1))
}

#[derive(Clone, Copy)]
struct Affine {
    x: Field,
    y: Field,
}

#[derive(Clone, Copy)]
struct Point {
    x: Field,
    y: Field,
    z: Field,
}

impl Point {
    const IDENTITY: Self = Self { x: Field::ZERO, y: Field::ONE, z: Field::ZERO };

    fn read(x: &[u8; 32], y: &[u8; 32]) -> Option<Self> {
        let (x, y) = (Field::read(x)?, Field::read(y)?);
        let right = x.squared() * x - (x.doubled() + x) + Field::new(COEFFICIENT);
        (y.squared() == right).then_some(Self { x, y, z: Field::ONE })
    }

    fn coordinates(&self) -> Option<([u8; 32], [u8; 32])> {
        let point = (self.z.is_zero() == 0).then(|| self.affine(self.z.inverse()))?;
        Some((point.x.bytes(), point.y.bytes()))
    }

    fn affine(&self, inverse: Field) -> Affine {
        let square = inverse.squared();
        Affine { x: self.x * square, y: self.y * square * inverse }
    }

    fn selecting(&self, other: &Self, mask: u64) -> Self {
        Self {
            x: self.x.selecting(other.x, mask),
            y: self.y.selecting(other.y, mask),
            z: self.z.selecting(other.z, mask),
        }
    }

    fn doubled(&self) -> Self {
        let (delta, gamma) = (self.z.squared(), self.y.squared());
        let beta = (self.x * gamma).doubled().doubled();
        let alpha = (self.x - delta) * (self.x + delta);
        let alpha = alpha.doubled() + alpha;
        let x = alpha.squared() - beta.doubled();
        Self {
            x,
            y: alpha * (beta - x) - gamma.doubled().squared().doubled(),
            z: (self.y + self.z).squared() - gamma - delta,
        }
    }

    fn doubled_times(&self, count: usize) -> Self {
        (0..count).fold(*self, |point, _| point.doubled())
    }

    fn adding(&self, other: &Affine, is_identity: u64) -> Self {
        let square = self.z.squared();
        let h = other.x * square - self.x;
        let hh = h.squared();
        let i = hh.doubled().doubled();
        let j = h * i;
        let r = (other.y * self.z * square - self.y).doubled();
        let v = self.x * i;
        let x = r.squared() - j - v.doubled();
        let sum = Self { x, y: r * (v - x) - (self.y * j).doubled(), z: (self.z + h).squared() - square - hh };
        let alone = Self { x: other.x, y: other.y, z: Field::ONE };
        sum.selecting(&alone, self.z.is_zero()).selecting(self, is_identity)
    }

    fn base_by_secret(scalar: &[u8; 32]) -> Self {
        let mut words = words(scalar);
        let tables = &BASE_TABLES[..];
        let raw = (words[0] << 1) & 127;
        let sign = black_box((raw >> 6).wrapping_neg());
        let (mut first, is_zero) = entry(((raw ^ (sign & 127)) + 1) >> 1, &tables[..DIGITS]);
        first.y = first.y.selecting(Field::ZERO - first.y, sign);
        let mut sum = Self { x: first.x, y: first.y, z: Field::ONE }.selecting(&Self::IDENTITY, is_zero);
        for chunk in 1..CHUNKS {
            let place = chunk * 6 - 1;
            let (word, shift) = (place / 64, place % 64);
            let next = if word < 3 && shift > 0 { words[word + 1] << (64 - shift) } else { 0 };
            let raw = ((words[word] >> shift) | next) & 127;
            let sign = black_box((raw >> 6).wrapping_neg());
            let table = if chunk + 1 == CHUNKS {
                &tables[(CHUNKS - 1) * DIGITS..]
            } else {
                &tables[chunk * DIGITS..(chunk + 1) * DIGITS]
            };
            let (mut point, is_zero) = entry(((raw ^ (sign & 127)) + 1) >> 1, table);
            point.y = point.y.selecting(Field::ZERO - point.y, sign);
            sum = sum.adding(&point, is_zero);
        }
        wipe(&mut words);
        sum
    }

    fn by_secret(&self, scalar: &[u8; 32]) -> Self {
        let multiples = affine(&multiples(&Affine { x: self.x, y: self.y }, 16));
        let mut words = words(scalar);
        let window = |place: usize| {
            let (word, shift) = (place / 64, place % 64);
            let next = words.get(word + 1).map_or(0, |next| next << 1 << (63 - shift));
            (words[word] >> shift | next) & 63
        };
        let (top, is_zero) = entry(((words[3] >> 62) + 1) >> 1, &multiples);
        let top = Self { x: top.x, y: top.y, z: Field::ONE };
        let mut sum = top.selecting(&Self::IDENTITY, is_zero);
        for index in (0..51).rev() {
            let raw = if index == 0 { words[0] << 1 & 63 } else { window(index * 5 - 1) };
            let sign = black_box((raw >> 5).wrapping_neg());
            let (mut point, is_zero) = entry(((raw ^ sign & 63) + 1) >> 1, &multiples);
            point.y = point.y.selecting(Field::ZERO - point.y, sign);
            sum = sum.doubled_times(5).adding(&point, is_zero);
        }
        wipe(&mut words);
        sum
    }
}

fn entry(digit: u64, points: &[Affine]) -> (Affine, u64) {
    let mut found = Affine { x: Field::ZERO, y: Field::ZERO };
    for (index, point) in (1..).zip(points) {
        let mask = zero_mask(index ^ digit);
        found.x = found.x.joined(point.x.masked(mask));
        found.y = found.y.joined(point.y.masked(mask));
    }
    (found, zero_mask(digit))
}

fn multiples(base: &Affine, count: usize) -> Vec<Point> {
    let mut points = vec![Point { x: base.x, y: base.y, z: Field::ONE }];
    for index in 1..count {
        let next = if index % 2 == 1 { points[index / 2].doubled() } else { points[index - 1].adding(base, 0) };
        points.push(next);
    }
    points
}

fn affine(points: &[Point]) -> Vec<Affine> {
    let mut product = Field::ONE;
    let before: Vec<_> = points
        .iter()
        .map(|point| {
            let before = product;
            product = before * point.z;
            before
        })
        .collect();
    let mut inverse = product.inverse();
    let mut affine: Vec<_> = points
        .iter()
        .zip(before)
        .rev()
        .map(|(point, before)| {
            let own = inverse * before;
            inverse = inverse * point.z;
            point.affine(own)
        })
        .collect();
    affine.reverse();
    affine
}

pub struct KeyAgreement([u8; 32]);

impl KeyAgreement {
    pub fn new(scalar: &[u8; 32]) -> Option<Self> {
        is_below(&words(scalar), &ORDER).then(|| Self(*scalar))
    }

    pub fn public_key(&self) -> Option<([u8; 32], [u8; 32])> {
        Point::base_by_secret(&self.0).coordinates()
    }

    pub fn shared_secret(&self, x: &[u8; 32], y: &[u8; 32]) -> Option<crate::SharedSecret> {
        Some(crate::SharedSecret(Point::read(x, y)?.by_secret(&self.0).coordinates()?.0))
    }
}

impl Drop for KeyAgreement {
    fn drop(&mut self) {
        wipe(&mut self.0);
    }
}

#[cfg(test)]
mod tests {
    use super::{Field, KeyAgreement, ORDER, PRIME, Point};
    use crate::tests::{array, random_words};
    use std::array::from_fn;

    fn bytes(words: [u64; 4]) -> [u8; 32] {
        from_fn(|index| words[3 - index / 8].to_be_bytes()[index % 8])
    }

    fn below_order(distance: u64) -> [u8; 32] {
        bytes([ORDER[0] - distance, ORDER[1], ORDER[2], ORDER[3]])
    }

    #[test]
    fn the_field_keeps_its_laws_near_the_prime() {
        let edges = [0, 1, 0xffff_ffff, 1 << 32, 0xffff_ffff_0000_0000, u64::MAX];
        let mut values = vec![];
        for high in edges {
            for middle in edges {
                values.extend(edges.iter().filter_map(|low| Field::read(&bytes([*low, middle, middle, high]))));
            }
        }
        let last = Field::read(&bytes([PRIME[0] - 1, PRIME[1], PRIME[2], PRIME[3]])).expect("below the prime");
        assert!(Field::read(&bytes(PRIME)).is_none());
        assert_eq!(last + Field::ONE, Field::ZERO);
        assert_eq!(Field::ZERO - Field::ONE, last);
        for (&value, &other) in values.iter().zip(values.iter().rev()) {
            assert_eq!(value.squared(), value * value);
            assert_eq!((value + other).squared(), value.squared() + other.squared() + value * other + other * value);
            assert_eq!((value + other) * (value - other), value.squared() - other.squared());
            assert_eq!(value * last, Field::ZERO - value);
            assert_eq!(value.doubled(), value + value);
            assert_eq!(value * value.inverse(), if value == Field::ZERO { value } else { Field::ONE });
            assert_eq!(Field::read(&value.bytes()), Some(value));
        }
    }

    #[test]
    fn both_ways_to_multiply_the_base_point_agree() {
        let base = Point { x: Field::new(super::BASE_X), y: Field::new(super::BASE_Y), z: Field::ONE };
        let small = [1, 2, 15, 16, 17, 31, 32].map(|value| bytes([value, 0, 0, 0]));
        let high = [1 << 63, 3 << 62].map(|value| bytes([0, 0, 0, value]));
        let filled = bytes([u64::MAX, u64::MAX, u64::MAX, u64::MAX >> 1]);
        let mut random = random_words(0x9e37_79b9_7f4a_7c15);
        let random = (0..40).map(|_| bytes([random(), random(), random(), random() >> 1]));
        let scalars = small.into_iter().chain(high).chain([filled]).chain((1..=34).map(below_order)).chain(random);
        for scalar in scalars {
            let own = Point::base_by_secret(&scalar).coordinates().expect("a point");
            assert_eq!(base.by_secret(&scalar).coordinates(), Some(own), "{scalar:x?}");
        }
        for scalar in [[0; 32], bytes(ORDER)] {
            assert!(Point::base_by_secret(&scalar).coordinates().is_none());
            assert!(base.by_secret(&scalar).coordinates().is_none());
        }
        let next = bytes([ORDER[0] + 1, ORDER[1], ORDER[2], ORDER[3]]);
        assert_eq!(Point::base_by_secret(&next).coordinates(), base.coordinates());
        assert_eq!(base.by_secret(&next).coordinates(), base.coordinates());
    }

    #[test]
    fn agrees_like_the_published_example() {
        let key = KeyAgreement::new(&array("7d7dc5f71eb29ddaf80d6214632eeae03d9058af1fb6d22ed80badb62bc1a534"));
        let key = key.expect("a key");
        let x = array("ead218590119e8876b29146ff89ca61770c4edbbf97d38ce385ed281d8a6b230");
        let y = array("28af61281fd35e2fa7002523acc85a429cb06ee6648325389f59edfce1405141");
        assert_eq!(key.public_key(), Some((x, y)));
        let x = array("700c48f77f56584c5cc632ca65640db91b6bacce3a4df6b42ce7cc838833d287");
        let y = array("db71e509e3fd9b060ddb20ba5c51dcc5948d46fbf640dfe0441782cab85fa4ac");
        let secret = array("46fc62106420ff012e54a434fbdd2d25ccc5852060561e68040dd7778997bd7b");
        assert!(key.shared_secret(&x, &y) == Some(crate::SharedSecret(secret)));
        assert!(key.shared_secret(&y, &x).is_none());
        assert!(KeyAgreement::new(&bytes(ORDER)).is_none());
        assert!(KeyAgreement::new(&[0; 32]).is_some_and(|key| key.public_key().is_none()));
    }
}
