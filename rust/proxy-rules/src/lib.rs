#![forbid(unsafe_code)]

mod address;
mod bypass;
mod endpoint;

pub use address::{cidr, ip_bytes, matches_network};
pub use bypass::{Style, Target, bypasses};
pub use endpoint::{Endpoint, Resolution, http_endpoint, parse_proxy_string, socks_endpoint, strip_user_info};

pub const MAX_TEXT_BYTES: usize = 65_536;
pub const MAX_HOST_BYTES: usize = 1_024;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Refused;

fn plain(text: &str, limit: usize) -> Result<(), Refused> {
    (text.len() <= limit && text.is_ascii()).then_some(()).ok_or(Refused)
}
