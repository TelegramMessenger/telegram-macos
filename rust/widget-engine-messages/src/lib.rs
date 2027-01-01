#![forbid(unsafe_code)]

mod event;
mod input;
pub mod row;

pub use event::{Event, Reply, ReplyKind};
pub use input::{Configuration, Input, Parameters, Viewport};

const PAYLOAD: usize = 32 << 20;
