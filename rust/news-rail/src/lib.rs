#![forbid(unsafe_code)]

mod relay;
mod tabs;

pub use relay::{Follow, Reading, Relay, Take};
pub use tabs::Tabs;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct NotAscii;

fn ascii(identity: &str) -> Result<&str, NotAscii> {
    identity.is_ascii().then_some(identity).ok_or(NotAscii)
}
