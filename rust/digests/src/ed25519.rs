use crate::curve25519::{Field, montgomery_multiple};
use crate::edwards::Point;
use crate::sha512::Sha512;
use crate::wipe::wipe;
use std::array::from_fn;

const ORDER: [u64; 4] = [0x5812_631a_5cf5_d3ed, 0x14de_f9de_a2f7_9cd6, 0, 1 << 60];
const BARRETT: [u64; 5] = [0xed9c_e5a3_0a2c_131b, 0x2106_215d_0863_29a7, 0xffff_ffff_ffff_ffeb, u64::MAX, 0xf];

#[derive(Clone)]
pub struct Verifier {
    commitment: [u64; 4],
    response: [u64; 4],
    key: Point,
    digest: Sha512,
}

impl Verifier {
    pub fn new(signature: &[u8; 64], public_key: &[u8; 32]) -> Option<Self> {
        let [a, b, c, d, response @ ..] = words::<8, 64>(signature);
        if response.iter().rev().ge(ORDER.iter().rev()) {
            return None;
        }
        let key = Point::new(words(public_key))?;
        let mut digest = Sha512::default();
        digest.update(&signature[..32]);
        digest.update(public_key);
        Some(Self { commitment: [a, b, c, d], response, key, digest })
    }

    pub fn update(&mut self, bytes: &[u8]) {
        self.digest.update(bytes);
    }

    pub fn is_valid(&self) -> bool {
        let challenge = reduced(words(&self.digest.finish()));
        let actual = Point::base_multiple_plus(&self.response, &self.key.negated(), &challenge).words();
        crate::full_width_difference(&actual, &self.commitment) == 0
    }
}

struct Secret {
    scalar: [u64; 4],
    prefix: [u8; 32],
}

impl Secret {
    fn new(seed: &[u8; 32]) -> Self {
        let mut digest = Sha512::hash(&[seed]);
        digest[0] &= 248;
        digest[31] = digest[31] & 127 | 64;
        let secret = Self {
            scalar: words(&from_fn::<_, 32, _>(|index| digest[index])),
            prefix: from_fn(|index| digest[index + 32]),
        };
        wipe(&mut digest);
        secret
    }
}

impl Drop for Secret {
    fn drop(&mut self) {
        wipe(&mut self.scalar);
        wipe(&mut self.prefix);
    }
}

pub fn public_key(seed: &[u8; 32]) -> [u8; 32] {
    bytes(Point::base_by_secret(&Secret::new(seed).scalar).words())
}

pub fn sign(seed: &[u8; 32], public_key: &[u8; 32], message: &[u8]) -> [u8; 64] {
    let secret = Secret::new(seed);
    let mut digest = Sha512::hash(&[&secret.prefix, message]);
    let mut wide = words(&digest);
    let mut nonce = reduced(wide);
    wipe(&mut digest);
    wipe(&mut wide);
    let commitment = bytes(Point::base_by_secret(&nonce).words());
    let challenge = reduced(words(&Sha512::hash(&[&commitment, public_key, message])));
    let mut sum: [u64; 8] = multiplied(&challenge, &secret.scalar);
    let mut carry = false;
    for (index, word) in sum.iter_mut().enumerate() {
        (*word, carry) = word.carrying_add(nonce.get(index).copied().unwrap_or(0), carry);
    }
    let response = bytes(reduced(sum));
    wipe(&mut nonce);
    wipe(&mut sum);
    from_fn(|index| if index < 32 { commitment[index] } else { response[index - 32] })
}

pub fn shared_secret(seed: &[u8; 32], public_key: &[u8; 32]) -> Option<crate::SharedSecret> {
    let y = Field::new(words(public_key));
    let u = (Field::ONE + y) * (Field::ONE - y).inverse();
    let secret = montgomery_multiple(u, &Secret::new(seed).scalar).words();
    (crate::full_width_difference(&secret, &[0; 4]) != 0).then(|| crate::SharedSecret(bytes(secret)))
}

pub(crate) fn words<const WORDS: usize, const BYTES: usize>(bytes: &[u8; BYTES]) -> [u64; WORDS] {
    from_fn(|word| u64::from_le_bytes(from_fn(|byte| bytes[word * 8 + byte])))
}

pub(crate) fn bytes(words: [u64; 4]) -> [u8; 32] {
    from_fn(|index| words[index / 8].to_le_bytes()[index % 8])
}

pub(crate) fn reduced(wide: [u64; 8]) -> [u64; 4] {
    let product: [u64; 10] = multiplied(&wide[3..], &BARRETT);
    let product: [u64; 9] = multiplied(&product[5..], &ORDER);
    let mut remainder: [u64; 5] = from_fn(|index| wide[index]);
    subtract(&mut remainder, &from_fn(|index| product[index]));
    for _ in 0..2 {
        let mut difference = remainder;
        let below = subtract(&mut difference, &from_fn(|index| ORDER.get(index).copied().unwrap_or(0)));
        let keeps = std::hint::black_box(u64::from(below).wrapping_neg());
        for (word, difference) in remainder.iter_mut().zip(difference) {
            *word = *word & keeps | difference & !keeps;
        }
    }
    from_fn(|index| remainder[index])
}

fn subtract(words: &mut [u64; 5], other: &[u64; 5]) -> bool {
    let mut borrow = false;
    for (word, other) in words.iter_mut().zip(other) {
        (*word, borrow) = word.borrowing_sub(*other, borrow);
    }
    borrow
}

fn multiplied<const COUNT: usize>(left: &[u64], right: &[u64]) -> [u64; COUNT] {
    let mut result = [0; COUNT];
    for (row, left) in left.iter().enumerate() {
        let mut carry = 0;
        for (column, right) in right.iter().enumerate() {
            let place = &mut result[row + column];
            (*place, carry) = left.carrying_mul_add(*right, *place, carry);
        }
        result[row + right.len()] = carry;
    }
    result
}
