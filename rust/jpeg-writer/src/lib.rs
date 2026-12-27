#![forbid(unsafe_code)]

mod baseline;
mod parts;
pub mod photo;
mod scan;
mod stream;
mod tables;
mod transform;

pub use baseline::encode;

#[cfg(test)]
mod tests;
