use argon2::{Algorithm, Argon2, Block, Params, Version};
use zeroize::Zeroize;

use crate::memory::{input, output};

const MEMORY: std::ops::RangeInclusive<u32> = 8..=262_144;
const PASSES: std::ops::RangeInclusive<u32> = 1..=64;
const LANES: std::ops::RangeInclusive<u32> = 1..=16;

fn argon2id(password: &[u8], salt: &[u8], memory: u32, passes: u32, lanes: u32, out: &mut [u8]) -> bool {
    if !MEMORY.contains(&memory) || !PASSES.contains(&passes) || !LANES.contains(&lanes) || memory < 8 * lanes {
        return false;
    }
    let Ok(params) = Params::new(memory, passes, lanes, Some(out.len())) else {
        return false;
    };
    let mut blocks = Vec::new();
    if blocks.try_reserve_exact(params.block_count()).is_err() {
        return false;
    }
    blocks.resize(params.block_count(), Block::default());
    let derived = Argon2::new(Algorithm::Argon2id, Version::V0x13, params).hash_password_into_with_memory(password, salt, out, &mut blocks).is_ok();
    blocks.iter_mut().for_each(|block| block.zeroize());
    if !derived {
        out.zeroize();
    }
    derived
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_argon2id(password: *const u8, password_length: usize, salt: *const u8, salt_length: usize, memory: u32, passes: u32, lanes: u32, out: *mut u8, count: usize) -> bool {
    unsafe { argon2id(input(password, password_length), input(salt, salt_length), memory, passes, lanes, output(out, count)) }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(text: &str) -> Vec<u8> {
        (0..text.len()).step_by(2).map(|index| u8::from_str_radix(&text[index..index + 2], 16).unwrap()).collect()
    }

    #[test]
    fn derives_what_the_reference_program_derives() {
        for (memory, passes, lanes, expected) in [
            (65_536, 2, 1, "09316115d5cf24ed5a15a31a3ba326e5cf32edc24702987c02b6566f61913cf7"),
            (256, 2, 1, "9dfeb910e80bad0311fee20f9c0e2b12c17987b4cac90c2ef54d5b3021c68bfe"),
            (256, 2, 2, "6d093c501fd5999645e0ea3bf620d7b8be7fd2db59c20d9fff9539da2bf57037"),
        ] {
            let mut out = [0u8; 32];
            assert!(argon2id(b"password", b"somesalt", memory, passes, lanes, &mut out));
            assert_eq!(out.to_vec(), hex(expected));
        }
    }

    #[test]
    fn costs_out_of_bounds_are_refused() {
        for (memory, passes, lanes) in [(0, 8, 1), (7, 8, 1), (262_145, 8, 1), (u32::MAX, 8, 1), (65_536, 0, 1), (65_536, 65, 1), (65_536, 8, 0), (65_536, 8, 17), (64, 1, 9)] {
            assert!(!argon2id(b"password", b"sixteen byte salt", memory, passes, lanes, &mut [0u8; 32]));
        }
        assert!(!argon2id(b"password", b"short", 64, 1, 1, &mut [0u8; 32]));
    }
}
