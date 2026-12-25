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
        0 => a.modpow(&b, &modulus),
        1 => ((a % &modulus) + &modulus - (b % &modulus)) % &modulus,
        2 => (a * b) % &modulus,
        3 => a * b,
        4 => a + b,
        _ => return -1,
    };
    unsafe { emit(&bytes_of(&result), out, capacity) }
}

const SMALL_PRIMES: [u32; 16] = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53];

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

fn miller_rabin_rounds(value: &BigUint, rounds: usize) -> bool {
    let one = BigUint::one();
    let two = BigUint::from(2u32);
    let minus_one = value - &one;
    let range = &minus_one - &one;
    let shift = minus_one.trailing_zeros().unwrap_or(0);
    let odd = &minus_one >> shift;
    let witness_len = (value.bits() as usize).div_ceil(8) + 8;
    let mut random = vec![0u8; witness_len * rounds];
    if getrandom::fill(&mut random).is_err() {
        return false;
    }
    'witness: for chunk in random.chunks_exact(witness_len) {
        let base = BigUint::from_bytes_be(chunk) % &range + &two;
        let mut x = base.modpow(&odd, value);
        if x == one || x == minus_one {
            continue;
        }
        for _ in 1..shift {
            x = (&x * &x) % value;
            if x == minus_one {
                continue 'witness;
            }
        }
        return false;
    }
    true
}

#[cfg(test)]
fn is_probable_prime(value: &BigUint, rounds: usize) -> bool {
    if let Some(result) = trial_division(value) {
        return result;
    }
    if rounds == 0 {
        return true;
    }
    if !miller_rabin_rounds(value, 1) {
        return false;
    }
    rounds == 1 || miller_rabin_rounds(value, rounds - 1)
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
    let p_needs_mr = p_small.is_none();
    let q_needs_mr = q_small.is_none();
    if p_needs_mr && !miller_rabin_rounds(&value, 1) {
        return false;
    }
    if q_needs_mr && !miller_rabin_rounds(&half, 1) {
        return false;
    }
    if p_needs_mr && !miller_rabin_rounds(&value, 63) {
        return false;
    }
    !q_needs_mr || miller_rabin_rounds(&half, 63)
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
    let encrypted = message.modpow(&e, &n).to_bytes_be();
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
