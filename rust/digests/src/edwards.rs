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

const BASE_CHUNKS: usize = 16;
const BASE_DIGITS: usize = 8;

static BASE_POINT: LazyLock<Point> = LazyLock::new(|| Point::new(BASE).expect("the base point"));
static ODD_BASE_MULTIPLES: LazyLock<Vec<Addend>> = LazyLock::new(|| BASE_POINT.odd_multiples(32));
static BASE_TABLES: LazyLock<(Vec<AffineAddend>, AffineAddend)> = LazyLock::new(|| {
    let mut points = Vec::with_capacity(BASE_CHUNKS * BASE_DIGITS + 1);
    let mut base = *BASE_POINT;
    for _ in 0..BASE_CHUNKS {
        let step = Addend::new(&base);
        let mut current = base;
        points.push(current);
        for _ in 1..BASE_DIGITS {
            current = current.adding(&step, false);
            points.push(current);
        }
        base = current.doubled(false);
        for _ in 0..11 {
            base = base.doubled(false);
        }
        base = base.doubled(true);
    }
    points.push(base);
    let mut addends = affine_addends(&points);
    let carry = addends.pop().expect("the carry point");
    (addends, carry)
});

#[derive(Clone, Copy)]
struct AffineAddend {
    sum: Field,
    difference: Field,
    scaled_t: Field,
}

impl AffineAddend {
    const IDENTITY: Self = Self { sum: Field::ONE, difference: Field::ONE, scaled_t: Field::ZERO };

    fn replace(&mut self, other: &Self, mask: u64) {
        self.sum.replace(&other.sum, mask);
        self.difference.replace(&other.difference, mask);
        self.scaled_t.replace(&other.scaled_t, mask);
    }

    fn negate(&mut self, mask: u64) {
        let old_sum = self.sum;
        self.sum.replace(&self.difference, mask);
        self.difference.replace(&old_sum, mask);
        let negated_t = Field::ZERO - self.scaled_t;
        self.scaled_t.replace(&negated_t, mask);
    }
}

fn affine_addends(points: &[Point]) -> Vec<AffineAddend> {
    let two_d = CONSTANTS.coefficient + CONSTANTS.coefficient;
    let mut product = Field::ONE;
    let mut before = Vec::with_capacity(points.len());
    for point in points {
        before.push(product);
        product = product * point.z;
    }
    let mut inverse = product.inverse();
    let mut addends = Vec::with_capacity(points.len());
    for (point, before) in points.iter().zip(before).rev() {
        let z_inv = inverse * before;
        inverse = inverse * point.z;
        let x = point.x * z_inv;
        let y = point.y * z_inv;
        addends.push(AffineAddend { sum: y + x, difference: y - x, scaled_t: x * y * two_d });
    }
    addends.reverse();
    addends
}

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

    fn adding_affine(&self, other: &AffineAddend) -> Self {
        let (a, b) = (self.y.minus(self.x) * other.difference, self.y.plus(self.x) * other.sum);
        let (c, d) = (self.t * other.scaled_t, self.z.plus(self.z));
        let (e, h, f, g) = (b.minus(a), b.plus(a), d.minus(c), d.plus(c));
        Self { x: e * f, y: g * h, z: f * g, t: e * h }
    }

    pub fn base_by_secret(scalar: &[u64; 4]) -> Self {
        let (tables, carry_point) = &*BASE_TABLES;
        let mut digits = [0i8; 64];
        let mut carry = 0u64;
        for (place, digit) in digits.iter_mut().enumerate() {
            let raw = (scalar[place / 16] >> (place % 16 * 4) & 15) + carry;
            carry = (raw + 8) >> 4;
            *digit = (raw as i64 - (carry as i64) * 16) as i8;
        }
        let mut sum = Self::IDENTITY;
        for step in (0..4).rev() {
            if step < 3 {
                sum = sum.doubled(false).doubled(false).doubled(false).doubled(true);
            }
            for chunk in 0..BASE_CHUNKS {
                let signed = digits[chunk * 4 + step];
                let negative = (signed >> 7) as u64;
                let magnitude = ((signed as i64 ^ negative as i64) - negative as i64) as u64;
                let table = &tables[chunk * BASE_DIGITS..(chunk + 1) * BASE_DIGITS];
                let mut addend = AffineAddend::IDENTITY;
                for (index, multiple) in (1..).zip(table) {
                    let other: u64 = index ^ magnitude;
                    addend.replace(multiple, black_box(((other | other.wrapping_neg()) >> 63).wrapping_sub(1)));
                }
                addend.negate(black_box(negative));
                sum = sum.adding_affine(&addend);
            }
        }
        let mut tail = AffineAddend::IDENTITY;
        tail.replace(carry_point, black_box(carry.wrapping_neg()));
        sum = sum.adding_affine(&tail);
        crate::wipe::wipe(&mut digits);
        sum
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
