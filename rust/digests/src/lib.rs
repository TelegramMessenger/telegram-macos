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
