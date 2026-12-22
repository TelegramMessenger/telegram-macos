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

fn is_probable_prime(value: &BigUint, rounds: usize) -> bool {
    let one = BigUint::one();
    let two = &one + &one;
    if *value < two {
        return false;
    }
    for small in [2u32, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37] {
        let small = BigUint::from(small);
        if *value == small {
            return true;
        }
        if (value % &small).is_zero() {
            return false;
        }
    }
    let minus_one = value - &one;
    let shift = minus_one.trailing_zeros().unwrap_or(0);
    let odd = &minus_one >> shift;
    let mut random = vec![0u8; value.to_bytes_be().len() + 8];
    'witness: for _ in 0..rounds {
        if getrandom::fill(&mut random).is_err() {
            return false;
        }
        let base = BigUint::from_bytes_be(&random) % (&minus_one - &one) + &two;
        let mut x = base.modpow(&odd, value);
        if x == one || x == minus_one {
            continue;
        }
        for _ in 1..shift {
            x = &x * &x % value;
            if x == minus_one {
                continue 'witness;
            }
        }
        return false;
    }
    true
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_big_is_safe_prime(data: *const u8, length: usize) -> bool {
    let value = unsafe { number(data, length) };
    is_probable_prime(&value, 64) && is_probable_prime(&((&value - BigUint::one()) >> 1u32), 64)
}

fn mask(seed: &[u8], length: usize) -> Vec<u8> {
    let mut result = Vec::with_capacity(length + 20);
    let mut counter = 0u32;
    while result.len() < length {
        result.extend_from_slice(&Sha1::new().chain_update(seed).chain_update(counter.to_be_bytes()).finalize());
        counter += 1;
    }
    result.truncate(length);
    result
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_rsa_oaep_encrypt(n: *const u8, n_length: usize, e: *const u8, e_length: usize, data: *const u8, length: usize, out: *mut u8, capacity: usize) -> isize {
    let (n, e, data) = unsafe { (number(n, n_length), number(e, e_length), input(data, length)) };
    let size = (n.bits() as usize).div_ceil(8);
    let mut seed = [0u8; 20];
    if size < 42 || data.len() > size - 42 || getrandom::fill(&mut seed).is_err() {
        return -1;
    }
    let mut block = Sha1::digest([]).to_vec();
    block.resize(size - 21 - data.len() - 1, 0);
    block.push(1);
    block.extend_from_slice(data);
    let block_mask = mask(&seed, block.len());
    block.iter_mut().zip(block_mask).for_each(|(value, mask)| *value ^= mask);
    let seed_mask = mask(&block, 20);
    seed.iter_mut().zip(seed_mask).for_each(|(value, mask)| *value ^= mask);
    let message = BigUint::from_bytes_be(&[&seed[..], &block].concat());
    let encrypted = message.modpow(&e, &n).to_bytes_be();
    let mut result = vec![0u8; size - encrypted.len()];
    result.extend_from_slice(&encrypted);
    unsafe { emit(&result, out, capacity) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_primes() {
        for (value, prime) in [(1u32, false), (2, true), (9, false), (561, false), (7919, true), (6601, false), (104729, true), (104730, false)] {
            assert_eq!(is_probable_prime(&BigUint::from(value), 20), prime, "{value}");
        }
        assert!(unsafe { pc_big_is_safe_prime([0u8, 23].as_ptr(), 2) });
        assert!(!unsafe { pc_big_is_safe_prime([0u8, 29].as_ptr(), 2) });
    }

    #[test]
    fn subtracts_below_zero_in_the_modulus() {
        let mut out = [0u8; 4];
        let count = unsafe { pc_big_combine(1, [3u8].as_ptr(), 1, [5u8].as_ptr(), 1, [7u8].as_ptr(), 1, out.as_mut_ptr(), 4) };
        assert_eq!((count, out[0]), (1, 5));
    }
}
