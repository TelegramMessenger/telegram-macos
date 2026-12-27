#![forbid(unsafe_code)]

mod baseline;
pub mod photo;
mod scan;
mod stream;
mod tables;
mod transform;

pub use baseline::encode;

#[cfg(test)]
mod tests;
