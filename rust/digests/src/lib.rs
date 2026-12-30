#![forbid(unsafe_code)]

mod aes;
mod curve25519;
mod ed25519;
mod edwards;
mod p256;
mod sha512;
#[cfg(test)]
mod tests;
mod wipe;

pub use aes::{Aes256, BLOCK as AES_BLOCK};
pub use ed25519::{Verifier, public_key, shared_secret, sign};
pub use p256::KeyAgreement;
pub use sha512::{Sha512, authenticate};
pub use wipe::wipe;

fn full_width_difference(left: &[u64; 4], right: &[u64; 4]) -> u64 {
    left.iter().zip(right).fold(0, |all, (a, b)| std::hint::black_box(all | (a ^ b)))
}

pub struct SharedSecret([u8; 32]);

impl SharedSecret {
    pub fn copy_to(&self, output: &mut [u8; 32]) {
        output.copy_from_slice(&self.0);
    }

    pub fn constant_time_eq(&self, other: &Self) -> bool {
        full_width_difference(&ed25519::words(&self.0), &ed25519::words(&other.0)) == 0
    }
}

impl PartialEq for SharedSecret {
    fn eq(&self, other: &Self) -> bool {
        self.constant_time_eq(other)
    }
}

impl Drop for SharedSecret {
    fn drop(&mut self) {
        wipe(&mut self.0);
    }
}
