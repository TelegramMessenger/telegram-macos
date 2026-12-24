use num_bigint::BigUint;
use num_traits::{One, Zero};
use sha1::{Digest, Sha1};

use crate::memory::{emit, input};

fn bytes_of(value: &BigUint) -> Vec<u8> {
    if value.is_zero() { Vec::new() } else { value.to_bytes_be() }
}

unsafe fn number(data: *const u8, length: usize) -> BigUint {
    BigUint::from_bytes_be(unsafe { input(data, length) })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_big_combine(operation: i32, a: *const u8, a_length: usize, b: *const u8, b_length: usize, modulus: *const u8, modulus_length: usize, out: *mut u8, capacity: usize) -> isize {
    let (a, b, modulus) = unsafe { (number(a, a_length), number(b, b_length), number(modulus, modulus_length)) };
    if operation < 3 && modulus.is_zero() {
        return -1;
    }
    let result = match operation {
        0 => modpow_fast(&a, &b, &modulus),
        1 => ((a % &modulus) + &modulus - (b % &modulus)) % &modulus,
        2 => (a * b) % &modulus,
        3 => a * b,
        4 => a + b,
        _ => return -1,
    };
    unsafe { emit(&bytes_of(&result), out, capacity) }
}

const SMALL_PRIMES: [u32; 16] = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53];

struct MontCtx {
    limbs: Vec<u64>,
    n0_inv: u64,
    one: Vec<u64>,
    minus_one: Vec<u64>,
    r2: Vec<u64>,
    bits: u64,
}

struct MontScratch {
    t: Vec<u64>,
    acc: Vec<u64>,
    tmp: Vec<u64>,
    table: Vec<u64>,
}

impl MontScratch {
    fn new(k: usize) -> Self {
        Self {
            t: vec![0; 2 * k + 2],
            acc: vec![0; k],
            tmp: vec![0; k],
            table: vec![0; 16 * k],
        }
    }
}

fn mont_n0_inv(n0: u64) -> u64 {
    let mut inv = 1u64;
    for _ in 0..6 {
        inv = inv.wrapping_mul(2u64.wrapping_sub(n0.wrapping_mul(inv)));
    }
    inv.wrapping_neg()
}

fn fill_limbs(value: &BigUint, out: &mut [u64]) {
    out.fill(0);
    for (dst, limb) in out.iter_mut().zip(value.iter_u64_digits()) {
        *dst = limb;
    }
}

#[inline(always)]
fn limbs_ge(a: &[u64], b: &[u64]) -> bool {
    for (&x, &y) in a.iter().rev().zip(b.iter().rev()) {
        if x != y {
            return x > y;
        }
    }
    true
}

#[inline(always)]
fn sub_limbs(a: &[u64], b: &[u64], out: &mut [u64]) {
    let mut borrow = 0u128;
    for ((dst, &x), &y) in out.iter_mut().zip(a).zip(b) {
        let diff = u128::from(x).wrapping_sub(u128::from(y) + borrow);
        *dst = diff as u64;
        borrow = (diff >> 127) & 1;
    }
}

#[inline(always)]
fn reduce_once(n: &[u64], hi: u64, body: &[u64], out: &mut [u64]) {
    if hi != 0 || limbs_ge(body, n) {
        sub_limbs(body, n, out);
    } else {
        out.copy_from_slice(body);
    }
}

fn mont_mul_const<const K: usize>(n: &[u64; K], n0_inv: u64, a: &[u64; K], b: &[u64; K], out: &mut [u64; K]) {
    let mut t = [0u64; K];
    let mut t_k = 0u64;
    for &ai_limb in a {
        let ai = u128::from(ai_limb);
        let mut carry = 0u128;
        for j in 0..K {
            let prod = ai * u128::from(b[j]) + u128::from(t[j]) + carry;
            t[j] = prod as u64;
            carry = prod >> 64;
        }
        let sum = u128::from(t_k) + carry;
        t_k = sum as u64;
        let t_k1 = (sum >> 64) as u64;

        let m = u128::from(t[0].wrapping_mul(n0_inv));
        let mut carry = (u128::from(t[0]) + m * u128::from(n[0])) >> 64;
        for j in 1..K {
            let prod = m * u128::from(n[j]) + u128::from(t[j]) + carry;
            t[j - 1] = prod as u64;
            carry = prod >> 64;
        }
        let sum = u128::from(t_k) + carry;
        t[K - 1] = sum as u64;
        t_k = t_k1 + (sum >> 64) as u64;
    }
    reduce_once(n, t_k, &t, out);
}

fn mont_sqr_const<const K: usize>(n: &[u64; K], n0_inv: u64, a: &[u64; K], out: &mut [u64; K]) {
    let mut p = [0u64; 64];
    let p = &mut p[..2 * K];
    for i in 0..K {
        let ai = u128::from(a[i]);
        let mut carry = 0u128;
        for j in (i + 1)..K {
            let prod = ai * u128::from(a[j]) + u128::from(p[i + j]) + carry;
            p[i + j] = prod as u64;
            carry = prod >> 64;
        }
        p[i + K] = carry as u64;
    }
    let mut carry = 0u64;
    for limb in &mut p[1..2 * K] {
        let next = *limb >> 63;
        *limb = (*limb << 1) | carry;
        carry = next;
    }
    let mut carry = 0u128;
    for i in 0..K {
        let sq = u128::from(a[i]) * u128::from(a[i]);
        let lo = u128::from(p[2 * i]) + u128::from(sq as u64) + carry;
        p[2 * i] = lo as u64;
        let hi = u128::from(p[2 * i + 1]) + (sq >> 64) + (lo >> 64);
        p[2 * i + 1] = hi as u64;
        carry = hi >> 64;
    }
    let mut extra = 0u64;
    for i in 0..K {
        let m = u128::from(p[i].wrapping_mul(n0_inv));
        let mut carry = (u128::from(p[i]) + m * u128::from(n[0])) >> 64;
        for j in 1..K {
            let prod = m * u128::from(n[j]) + u128::from(p[i + j]) + carry;
            p[i + j] = prod as u64;
            carry = prod >> 64;
        }
        let sum = u128::from(p[i + K]) + carry + u128::from(extra);
        p[i + K] = sum as u64;
        extra = (sum >> 64) as u64;
    }
    reduce_once(n, extra, &p[K..2 * K], out);
}

fn mont_mul(n: &[u64], n0_inv: u64, a: &[u64], b: &[u64], out: &mut [u64], t: &mut [u64]) {
    let k = n.len();
    if k == 32 {
        mont_mul_const::<32>(
            n.try_into().unwrap(),
            n0_inv,
            a.try_into().unwrap(),
            b.try_into().unwrap(),
            out.try_into().unwrap(),
        );
        return;
    }
    if k == 16 {
        mont_mul_const::<16>(
            n.try_into().unwrap(),
            n0_inv,
            a.try_into().unwrap(),
            b.try_into().unwrap(),
            out.try_into().unwrap(),
        );
        return;
    }
    let n = &n[..k];
    let a = &a[..k];
    let b = &b[..k];
    let out = &mut out[..k];
    let t = &mut t[..k + 2];
    t.fill(0);
    for &ai_limb in a {
        let ai = u128::from(ai_limb);
        let mut carry = 0u128;
        for j in 0..k {
            let prod = ai * u128::from(b[j]) + u128::from(t[j]) + carry;
            t[j] = prod as u64;
            carry = prod >> 64;
        }
        let sum = u128::from(t[k]) + carry;
        t[k] = sum as u64;
        t[k + 1] = (sum >> 64) as u64;

        let m = u128::from(t[0].wrapping_mul(n0_inv));
        let first = u128::from(t[0]) + m * u128::from(n[0]);
        let mut carry = first >> 64;
        for j in 1..k {
            let prod = m * u128::from(n[j]) + u128::from(t[j]) + carry;
            t[j - 1] = prod as u64;
            carry = prod >> 64;
        }
        let sum = u128::from(t[k]) + carry;
        t[k - 1] = sum as u64;
        t[k] = t[k + 1] + (sum >> 64) as u64;
        t[k + 1] = 0;
    }
    reduce_once(n, t[k], &t[..k], out);
}

fn mont_sqr(n: &[u64], n0_inv: u64, a: &[u64], out: &mut [u64], t: &mut [u64]) {
    let k = n.len();
    if k == 32 {
        mont_sqr_const::<32>(n.try_into().unwrap(), n0_inv, a.try_into().unwrap(), out.try_into().unwrap());
        return;
    }
    if k == 16 {
        mont_sqr_const::<16>(n.try_into().unwrap(), n0_inv, a.try_into().unwrap(), out.try_into().unwrap());
        return;
    }
    let p = &mut t[..2 * k];
    p.fill(0);
    for i in 0..k {
        let ai = u128::from(a[i]);
        let mut carry = 0u128;
        for j in (i + 1)..k {
            let prod = ai * u128::from(a[j]) + u128::from(p[i + j]) + carry;
            p[i + j] = prod as u64;
            carry = prod >> 64;
        }
        p[i + k] = carry as u64;
    }
    let mut carry = 0u64;
    for limb in &mut p[1..2 * k] {
        let next = *limb >> 63;
        *limb = (*limb << 1) | carry;
        carry = next;
    }
    let mut carry = 0u128;
    for i in 0..k {
        let sq = u128::from(a[i]) * u128::from(a[i]);
        let lo = u128::from(p[2 * i]) + u128::from(sq as u64) + carry;
        p[2 * i] = lo as u64;
        let hi = u128::from(p[2 * i + 1]) + (sq >> 64) + (lo >> 64);
        p[2 * i + 1] = hi as u64;
        carry = hi >> 64;
    }
    let mut extra = 0u64;
    for i in 0..k {
        let m = u128::from(p[i].wrapping_mul(n0_inv));
        let mut carry = (u128::from(p[i]) + m * u128::from(n[0])) >> 64;
        for j in 1..k {
            let prod = m * u128::from(n[j]) + u128::from(p[i + j]) + carry;
            p[i + j] = prod as u64;
            carry = prod >> 64;
        }
        let sum = u128::from(p[i + k]) + carry + u128::from(extra);
        p[i + k] = sum as u64;
        extra = (sum >> 64) as u64;
    }
    reduce_once(n, extra, &p[k..2 * k], out);
}

#[inline(always)]
fn exp_bit(exp: &[u64], pos: usize) -> u32 {
    ((exp[pos / 64] >> (pos % 64)) & 1) as u32
}

impl MontCtx {
    fn new(modulus: &BigUint) -> Option<Self> {
        let limbs: Vec<u64> = modulus.iter_u64_digits().collect();
        let k = limbs.len();
        if k == 0 || (limbs[0] & 1) == 0 || (k == 1 && limbs[0] < 3) {
            return None;
        }
        let n0_inv = mont_n0_inv(limbs[0]);
        let r_big = (BigUint::one() << (64 * k)) % modulus;
        let r2_big = (&r_big * &r_big) % modulus;
        let mut one = vec![0u64; k];
        let mut r2 = vec![0u64; k];
        fill_limbs(&r_big, &mut one);
        fill_limbs(&r2_big, &mut r2);
        let mut minus_one = vec![0u64; k];
        sub_limbs(&limbs, &one, &mut minus_one);
        Some(Self { limbs, n0_inv, one, minus_one, r2, bits: modulus.bits() })
    }

    fn k(&self) -> usize {
        self.limbs.len()
    }

    fn to_mont(&self, val: &[u64], out: &mut [u64], t: &mut [u64]) {
        mont_mul(&self.limbs, self.n0_inv, val, &self.r2, out, t);
    }

    fn from_mont(&self, val: &[u64], out: &mut [u64], t: &mut [u64]) {
        let k = self.k();
        t[..k].copy_from_slice(&val[..k]);
        t[k..k + 2].fill(0);
        for _ in 0..k {
            let m = u128::from(t[0].wrapping_mul(self.n0_inv));
            let first = u128::from(t[0]) + m * u128::from(self.limbs[0]);
            let mut carry = first >> 64;
            for j in 1..k {
                let prod = m * u128::from(self.limbs[j]) + u128::from(t[j]) + carry;
                t[j - 1] = prod as u64;
                carry = prod >> 64;
            }
            let sum = u128::from(t[k]) + carry;
            t[k - 1] = sum as u64;
            t[k] = (sum >> 64) as u64;
        }
        reduce_once(&self.limbs, t[k], &t[..k], out);
    }

    fn pow_mont_in_domain(&self, base_mont: &[u64], exp: &[u64], scratch: &mut MontScratch) {
        let k = self.k();
        let Some(top_limb) = exp.iter().rposition(|&w| w != 0) else {
            scratch.acc.copy_from_slice(&self.one);
            return;
        };
        let exp_bits = top_limb * 64 + (64 - exp[top_limb].leading_zeros() as usize);
        if exp_bits <= 32 {
            scratch.acc.copy_from_slice(&self.one);
            let e = exp[0] as u32;
            let mut bit = 1u32 << (31 - e.leading_zeros());
            while bit != 0 {
                mont_sqr(&self.limbs, self.n0_inv, &scratch.acc, &mut scratch.tmp, &mut scratch.t);
                std::mem::swap(&mut scratch.acc, &mut scratch.tmp);
                if (e & bit) != 0 {
                    mont_mul(&self.limbs, self.n0_inv, &scratch.acc, base_mont, &mut scratch.tmp, &mut scratch.t);
                    std::mem::swap(&mut scratch.acc, &mut scratch.tmp);
                }
                bit >>= 1;
            }
            return;
        }
        scratch.table[..k].copy_from_slice(&base_mont[..k]);
        mont_sqr(&self.limbs, self.n0_inv, base_mont, &mut scratch.tmp, &mut scratch.t);
        for i in 1..16 {
            let (prev_slice, cur_slice) = scratch.table.split_at_mut(i * k);
            let prev = &prev_slice[(i - 1) * k..i * k];
            mont_mul(&self.limbs, self.n0_inv, prev, &scratch.tmp, &mut cur_slice[..k], &mut scratch.t);
        }
        let mut started = false;
        scratch.acc.copy_from_slice(&self.one);
        let mut pos = exp_bits;
        while pos > 0 {
            if exp_bit(exp, pos - 1) == 0 {
                if started {
                    mont_sqr(&self.limbs, self.n0_inv, &scratch.acc, &mut scratch.tmp, &mut scratch.t);
                    std::mem::swap(&mut scratch.acc, &mut scratch.tmp);
                }
                pos -= 1;
                continue;
            }
            let max_len = pos.min(5);
            let mut val = 0u32;
            let mut len = 0usize;
            for step in 0..max_len {
                val = (val << 1) | exp_bit(exp, pos - 1 - step);
                len += 1;
            }
            while (val & 1) == 0 {
                val >>= 1;
                len -= 1;
            }
            let idx = (val as usize) >> 1;
            let entry = &scratch.table[idx * k..(idx + 1) * k];
            if started {
                for _ in 0..len {
                    mont_sqr(&self.limbs, self.n0_inv, &scratch.acc, &mut scratch.tmp, &mut scratch.t);
                    std::mem::swap(&mut scratch.acc, &mut scratch.tmp);
                }
                mont_mul(&self.limbs, self.n0_inv, &scratch.acc, entry, &mut scratch.tmp, &mut scratch.t);
                std::mem::swap(&mut scratch.acc, &mut scratch.tmp);
            } else {
                scratch.acc.copy_from_slice(entry);
                started = true;
            }
            pos -= len;
        }
    }

    fn modpow(&self, base: &BigUint, exp: &BigUint, modulus: &BigUint) -> BigUint {
        let k = self.k();
        let mut scratch = MontScratch::new(k);
        let reduced_base = if base >= modulus { base % modulus } else { base.clone() };
        let mut base_limbs = vec![0u64; k];
        fill_limbs(&reduced_base, &mut base_limbs);
        let mut base_mont = vec![0u64; k];
        self.to_mont(&base_limbs, &mut base_mont, &mut scratch.t);
        let exp_limbs: Vec<u64> = exp.iter_u64_digits().collect();
        self.pow_mont_in_domain(&base_mont, &exp_limbs, &mut scratch);
        self.from_mont(&scratch.acc, &mut scratch.tmp, &mut scratch.t);
        let mut bytes = Vec::with_capacity(k * 8);
        for &limb in &scratch.tmp {
            bytes.extend_from_slice(&limb.to_le_bytes());
        }
        BigUint::from_bytes_le(&bytes)
    }
}

fn modpow_fast(base: &BigUint, exp: &BigUint, modulus: &BigUint) -> BigUint {
    if let Some(ctx) = MontCtx::new(modulus) {
        ctx.modpow(base, exp, modulus)
    } else {
        base.modpow(exp, modulus)
    }
}

fn trial_division(value: &BigUint) -> Option<bool> {
    if value.bits() <= 32 {
        let small_val = value.iter_u32_digits().next().unwrap_or(0);
        if small_val < 2 {
            return Some(false);
        }
        for small in SMALL_PRIMES {
            if small_val == small {
                return Some(true);
            }
            if small_val % small == 0 {
                return Some(false);
            }
        }
        return None;
    }
    for small in SMALL_PRIMES {
        if (value % small).is_zero() {
            return Some(false);
        }
    }
    None
}

fn is_valid_witness(cand: &[u64], minus_one: &[u64]) -> bool {
    let at_least_two = cand[0] >= 2 || cand[1..].iter().any(|&w| w != 0);
    at_least_two && !limbs_ge(cand, minus_one)
}

fn sample_witness(cand: &mut [u64], minus_one: &[u64], top_mask: u64, bytes: &mut [u8]) -> bool {
    for _ in 0..64 {
        if getrandom::fill(bytes).is_err() {
            return false;
        }
        for (dst, chunk) in cand.iter_mut().zip(bytes.chunks_exact(8)) {
            *dst = u64::from_le_bytes(chunk.try_into().unwrap());
        }
        if let Some(last) = cand.last_mut() {
            *last &= top_mask;
        }
        if is_valid_witness(cand, minus_one) {
            return true;
        }
    }
    false
}

fn miller_rabin_with_ctx(ctx: &MontCtx, odd_limbs: &[u64], shift: u64, minus_one_limbs: &[u64], rounds: usize) -> bool {
    let k = ctx.k();
    let rem_bits = (ctx.bits % 64) as u32;
    let top_mask = if rem_bits == 0 { u64::MAX } else { (1u64 << rem_bits) - 1 };
    let mut scratch = MontScratch::new(k);
    let mut base_limbs = vec![0u64; k];
    let mut base_mont = vec![0u64; k];
    let mut rand_bytes = vec![0u8; k * 8];
    'witness: for _ in 0..rounds {
        if !sample_witness(&mut base_limbs, minus_one_limbs, top_mask, &mut rand_bytes) {
            return false;
        }
        ctx.to_mont(&base_limbs, &mut base_mont, &mut scratch.t);
        ctx.pow_mont_in_domain(&base_mont, odd_limbs, &mut scratch);
        if scratch.acc == ctx.one || scratch.acc == ctx.minus_one {
            continue;
        }
        for _ in 1..shift {
            mont_sqr(&ctx.limbs, ctx.n0_inv, &scratch.acc, &mut scratch.tmp, &mut scratch.t);
            std::mem::swap(&mut scratch.acc, &mut scratch.tmp);
            if scratch.acc == ctx.minus_one {
                continue 'witness;
            }
        }
        return false;
    }
    true
}

struct PrimeCheck {
    ctx: MontCtx,
    odd: Vec<u64>,
    shift: u64,
    minus_one: Vec<u64>,
}

impl PrimeCheck {
    fn new(value: &BigUint) -> Option<Self> {
        let ctx = MontCtx::new(value)?;
        let minus_one_big = value - BigUint::one();
        let shift = minus_one_big.trailing_zeros().unwrap_or(0);
        let odd_big = &minus_one_big >> shift;
        let k = ctx.k();
        let mut minus_one = vec![0u64; k];
        fill_limbs(&minus_one_big, &mut minus_one);
        let odd: Vec<u64> = odd_big.iter_u64_digits().collect();
        Some(Self { ctx, odd, shift, minus_one })
    }

    fn test(&self, rounds: usize) -> bool {
        miller_rabin_with_ctx(&self.ctx, &self.odd, self.shift, &self.minus_one, rounds)
    }
}

#[cfg(test)]
fn is_probable_prime(value: &BigUint, rounds: usize) -> bool {
    if let Some(result) = trial_division(value) {
        return result;
    }
    if rounds == 0 {
        return true;
    }
    let Some(check) = PrimeCheck::new(value) else {
        return false;
    };
    check.test(1) && (rounds == 1 || check.test(rounds - 1))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_big_is_safe_prime(data: *const u8, length: usize) -> bool {
    let value = unsafe { number(data, length) };
    if value < BigUint::from(5u32) {
        return false;
    }
    let half = (&value - BigUint::one()) >> 1u32;
    let p_small = trial_division(&value);
    if p_small == Some(false) {
        return false;
    }
    let q_small = trial_division(&half);
    if q_small == Some(false) {
        return false;
    }
    let p_check = if p_small.is_none() {
        let Some(check) = PrimeCheck::new(&value) else { return false };
        if !check.test(1) {
            return false;
        }
        Some(check)
    } else {
        None
    };
    let q_check = if q_small.is_none() {
        let Some(check) = PrimeCheck::new(&half) else { return false };
        if !check.test(1) {
            return false;
        }
        Some(check)
    } else {
        None
    };
    if let Some(check) = p_check
        && !check.test(63)
    {
        return false;
    }
    q_check.is_none_or(|check| check.test(63))
}

fn xor_mgf1(seed: &[u8], target: &mut [u8]) {
    let mut counter = 0u32;
    let mut offset = 0usize;
    while offset < target.len() {
        let digest = Sha1::new().chain_update(seed).chain_update(counter.to_be_bytes()).finalize();
        let take = (target.len() - offset).min(digest.len());
        for index in 0..take {
            target[offset + index] ^= digest[index];
        }
        offset += take;
        counter += 1;
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_rsa_oaep_encrypt(n: *const u8, n_length: usize, e: *const u8, e_length: usize, data: *const u8, length: usize, out: *mut u8, capacity: usize) -> isize {
    let (n, e, data) = unsafe { (number(n, n_length), number(e, e_length), input(data, length)) };
    let size = (n.bits() as usize).div_ceil(8);
    if size < 42 || data.len() > size - 42 {
        return -1;
    }
    let mut encoded = vec![0u8; size - 1];
    let (seed, block) = encoded.split_at_mut(20);
    if getrandom::fill(seed).is_err() {
        return -1;
    }
    let label_hash = Sha1::digest([]);
    block[..20].copy_from_slice(&label_hash);
    let data_start = block.len() - data.len();
    block[data_start - 1] = 1;
    block[data_start..].copy_from_slice(data);
    xor_mgf1(seed, block);
    xor_mgf1(block, seed);
    let message = BigUint::from_bytes_be(&encoded);
    let encrypted = modpow_fast(&message, &e, &n).to_bytes_be();
    let mut result = vec![0u8; size];
    result[size - encrypted.len()..].copy_from_slice(&encrypted);
    unsafe { emit(&result, out, capacity) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_primes() {
        for (value, prime) in [
            (0u32, false),
            (1, false),
            (2, true),
            (3, true),
            (4, false),
            (5, true),
            (9, false),
            (53, true),
            (561, false),
            (7919, true),
            (6601, false),
            (104729, true),
            (104730, false),
        ] {
            assert_eq!(is_probable_prime(&BigUint::from(value), 20), prime, "{value}");
        }
        for &(candidate, safe) in &[(2u16, false), (3, false), (5, true), (7, true), (11, true), (13, false), (23, true), (29, false), (47, true), (59, true), (83, true), (107, true), (109, false)] {
            let bytes = candidate.to_be_bytes();
            assert_eq!(unsafe { pc_big_is_safe_prime(bytes.as_ptr(), bytes.len()) }, safe, "{candidate}");
        }
        let safe = BigUint::parse_bytes(b"ffffffffffffffffc90fdaa22168c234c4c6628b80dc1cd129024e088a67cc74020bbea63b139b22514a08798e3404ddef9519b3cd3a431b302b0a6df25f14374fe1356d6d51c245e485b576625e7ec6f44c42e9a637ed6b0bff5cb6f406b7edee386bfb5a899fa5ae9f24117c4b1fe649286651ece65381ffffffffffffffff", 16).unwrap();
        let bytes = safe.to_bytes_be();
        assert!(unsafe { pc_big_is_safe_prime(bytes.as_ptr(), bytes.len()) });
        let not_safe = (&safe + BigUint::from(2u32)).to_bytes_be();
        assert!(!unsafe { pc_big_is_safe_prime(not_safe.as_ptr(), not_safe.len()) });
    }

    #[test]
    fn montgomery_modpow_matches_biguint_across_sizes() {
        let mut seed = 0x1234_5678_9abc_def0u64;
        let mut next = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            seed
        };
        for limb_count in [1usize, 2, 4, 8, 16, 32] {
            let mut n_limbs: Vec<u64> = (0..limb_count).map(|_| next()).collect();
            n_limbs[0] |= 1;
            n_limbs[limb_count - 1] |= 1u64 << 63;
            let n_bytes: Vec<u8> = n_limbs.iter().flat_map(|w| w.to_le_bytes()).collect();
            let n = BigUint::from_bytes_le(&n_bytes);
            let ctx = MontCtx::new(&n).unwrap();
            let bases = [
                BigUint::zero(),
                BigUint::one(),
                BigUint::from(2u32),
                &n - BigUint::one(),
                &n + BigUint::from(17u32),
                BigUint::from_bytes_le(&(0..limb_count).flat_map(|_| next().to_le_bytes()).collect::<Vec<_>>()),
            ];
            let exps = [
                BigUint::zero(),
                BigUint::one(),
                BigUint::from(2u32),
                BigUint::from(65537u32),
                BigUint::from_bytes_le(&(0..limb_count).flat_map(|_| next().to_le_bytes()).collect::<Vec<_>>()),
            ];
            for base in &bases {
                for exp in &exps {
                    assert_eq!(ctx.modpow(base, exp, &n), base.modpow(exp, &n), "limbs={limb_count}");
                }
            }
        }
    }

    #[test]
    fn subtracts_below_zero_in_the_modulus() {
        let mut out = [0u8; 4];
        let count = unsafe { pc_big_combine(1, [3u8].as_ptr(), 1, [5u8].as_ptr(), 1, [7u8].as_ptr(), 1, out.as_mut_ptr(), 4) };
        assert_eq!((count, out[0]), (1, 5));
    }

    #[test]
    fn rsa_oaep_round_trips_structure() {
        let mut n = vec![0u8; 64];
        n[0] = 0xc0;
        n[63] = 0x01;
        let e = [1u8];
        let payload = b"telegram-oaep-check";
        let mut out = vec![0u8; 64];
        let written = unsafe { pc_rsa_oaep_encrypt(n.as_ptr(), n.len(), e.as_ptr(), e.len(), payload.as_ptr(), payload.len(), out.as_mut_ptr(), out.len()) };
        assert_eq!(written, 64);
        assert_eq!(out[0], 0);
        let mut seed = out[1..21].to_vec();
        let mut db = out[21..].to_vec();
        xor_mgf1(&db, &mut seed);
        xor_mgf1(&seed, &mut db);
        assert_eq!(&db[..20], Sha1::digest([]).as_slice());
        let sep = db[20..].iter().position(|&b| b == 1).unwrap() + 20;
        assert!(db[20..sep].iter().all(|&b| b == 0));
        assert_eq!(&db[sep + 1..], payload);
    }
}
