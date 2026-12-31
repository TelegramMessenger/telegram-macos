#![deny(unsafe_code)]

mod export;
mod follow;
mod stream;
#[cfg(windows)]
mod system;
#[cfg(not(windows))]
#[path = "absent.rs"]
mod system;
