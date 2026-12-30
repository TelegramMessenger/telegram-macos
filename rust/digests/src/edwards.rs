use crate::curve25519::Field;
use std::hint::black_box;
use std::sync::LazyLock;

const BASE: [u64; 4] = [0x6666_6666_6666_6658, 0x6666_6666_6666_6666, 0x6666_6666_6666_6666, 0x6666_6666_6666_6666];

struct Constants {
    coefficient: Field,
    root_of_minus_one: Field,
}

static CONSTANTS: LazyLock<Constants> = LazyLock::new(|| {
    let two = Field::small(2);
    Constants {
        coefficient: (Field::ZERO - Field::small(121_665)) * Field::small(121_666).inverse(),
        root_of_minus_one: two.fourth_root().squared() * two,
    }
});

static BASE_POINT: LazyLock<Point> = LazyLock::new(|| Point::new(BASE).expect("the base point"));
static ODD_BASE_MULTIPLES: LazyLock<Vec<Addend>> = LazyLock::new(|| BASE_POINT.odd_multiples(32));
static BASE_MULTIPLES: LazyLock<Vec<Addend>> = LazyLock::new(|| {
    let step = Addend::new(&BASE_POINT);
    let multiples = std::iter::successors(Some(Point::IDENTITY), |point| Some(point.adding(&step, false)));
    multiples.take(16).map(|point| Addend::new(&point)).collect()
});

#[derive(Clone, Copy)]
struct Addend {
    sum: Field,
    difference: Field,
    double_z: Field,
    scaled_t: Field,
}

impl Addend {
    fn new(point: &Point) -> Self {
        let coefficient = CONSTANTS.coefficient;
        Self {
            sum: point.y + point.x,
            difference: point.y - point.x,
            double_z: point.z + point.z,
            scaled_t: point.t * (coefficient + coefficient),
        }
    }

    fn replace(&mut self, other: &Self, mask: u64) {
        self.sum.replace(&other.sum, mask);
        self.difference.replace(&other.difference, mask);
        self.double_z.replace(&other.double_z, mask);
        self.scaled_t.replace(&other.scaled_t, mask);
    }
}

#[derive(Clone, Copy)]
pub struct Point {
    x: Field,
    y: Field,
    z: Field,
    t: Field,
}

impl Point {
    const IDENTITY: Self = Self { x: Field::ZERO, y: Field::ONE, z: Field::ONE, t: Field::ZERO };

    pub fn new(words: [u64; 4]) -> Option<Self> {
        let y = Field::new(words);
        let square = y.squared();
        let (top, bottom) = (square - Field::ONE, CONSTANTS.coefficient * square + Field::ONE);
        let cube = bottom.squared() * bottom;
        let mut x = top * cube * (top * cube.squared() * bottom).fourth_root();
        let check = bottom * x.squared();
        if check != top {
            if check != Field::ZERO - top {
                return None;
            }
            x = x * CONSTANTS.root_of_minus_one;
        }
        let is_negative = words[3] >> 63 == 1;
        if x.is_odd() != is_negative {
            x = Field::ZERO - x;
        }
        let own = [words[0], words[1], words[2], words[3] & u64::MAX >> 1];
        (x.is_odd() == is_negative && y.words() == own).then(|| Self { x, y, z: Field::ONE, t: x * y })
    }

    pub fn words(&self) -> [u64; 4] {
        let inverse = self.z.inverse();
        let mut words = (self.y * inverse).words();
        words[3] |= u64::from((self.x * inverse).is_odd()) << 63;
        words
    }

    pub fn negated(&self) -> Self {
        Self { x: Field::ZERO - self.x, t: Field::ZERO - self.t, ..*self }
    }

    fn adding(&self, other: &Addend, is_negative: bool) -> Self {
        let (less, more) = if is_negative { (other.sum, other.difference) } else { (other.difference, other.sum) };
        let (a, b) = (self.y.minus(self.x) * less, self.y.plus(self.x) * more);
        let (c, d) = (self.t * other.scaled_t, self.z * other.double_z);
        let (e, h, less, more) = (b.minus(a), b.plus(a), d.minus(c), d.plus(c));
        let (f, g) = if is_negative { (more, less) } else { (less, more) };
        Self { x: e * f, y: g * h, z: f * g, t: e * h }
    }

    fn doubled(&self, keeps_t: bool) -> Self {
        let (a, b, c) = (self.x.squared(), self.y.squared(), self.z.squared());
        let h = a.plus(b);
        let (e, g) = (h.minus(self.x.plus(self.y).squared()), a.minus(b));
        let f = c.plus(c).plus(g);
        Self { x: e * f, y: g * h, z: f * g, t: if keeps_t { e * h } else { self.t } }
    }

    fn odd_multiples(&self, count: usize) -> Vec<Addend> {
        let step = Addend::new(&self.doubled(true));
        let multiples = std::iter::successors(Some(*self), |point| Some(point.adding(&step, false)));
        multiples.take(count).map(|point| Addend::new(&point)).collect()
    }

    pub fn base_by_secret(scalar: &[u64; 4]) -> Self {
        let multiples = &*BASE_MULTIPLES;
        (0..64).rev().fold(Self::IDENTITY, |sum, place| {
            let digit = scalar[place / 16] >> (place % 16 * 4) & 15;
            let mut addend = multiples[0];
            for (index, multiple) in (0..).zip(multiples).skip(1) {
                let other: u64 = index ^ digit;
                addend.replace(multiple, black_box(((other | other.wrapping_neg()) >> 63).wrapping_sub(1)));
            }
            sum.doubled(false).doubled(false).doubled(false).doubled(true).adding(&addend, false)
        })
    }

    pub fn base_multiple_plus(scalar: &[u64; 4], other: &Self, other_scalar: &[u64; 4]) -> Self {
        let (digits, other_digits) = (signed_digits(scalar, 7), signed_digits(other_scalar, 5));
        let (base_multiples, multiples) = (&*ODD_BASE_MULTIPLES, other.odd_multiples(8));
        let mut sum = Self::IDENTITY;
        for (digit, other_digit) in digits.into_iter().zip(other_digits).rev() {
            sum = sum.doubled(digit != 0 || other_digit != 0);
            for (digit, multiples) in [(digit, base_multiples), (other_digit, &multiples)] {
                if digit != 0 {
                    sum = sum.adding(&multiples[usize::from(digit.unsigned_abs()) / 2], digit < 0);
                }
            }
        }
        sum
    }
}

fn signed_digits(scalar: &[u64; 4], width: usize) -> [i8; 257] {
    let (mut digits, mut place, mut carry) = ([0; 257], 0, 0);
    while place < digits.len() {
        let (word, shift) = (place / 64, place % 64);
        let mut window = scalar.get(word).map_or(0, |word| word >> shift);
        if shift > 64 - width {
            window |= scalar.get(word + 1).map_or(0, |next| next << (64 - shift));
        }
        let value = (window & ((1 << width) - 1)) as i32 + carry;
        if value & 1 == 0 {
            place += 1;
            continue;
        }
        carry = value >> (width - 1);
        digits[place] = (value - (carry << width)) as i8;
        place += width;
    }
    digits
}
