#![forbid(unsafe_code)]

use telegram_image_wire::wire::{Reader, Writer};

pub mod catalog;
mod compile;
mod diagnostic;
mod other;
pub mod widget;

pub use compile::{Import, Module, Profile, Reply, Request};
pub use diagnostic::{Diagnostic, Edit, bounded, located};
pub use loom_compiler::Trust;
pub use loom_tools::sandbox::Profile as Sandbox;
pub use other::{DeveloperCall, EditReply, EditRequest, Operation, SKIN, SkinRequest};

#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    Truncated,
    Trailing,
    Limit,
    Tag,
    Malformed,
    Duplicate,
    Import,
    Profile,
    EmptyId,
}

type Result<T> = std::result::Result<T, Refusal>;

fn finish<T>(rest: Reader, value: T) -> Result<T> {
    if rest.0.is_empty() { Ok(value) } else { Err(Refusal::Trailing) }
}

fn limit(n: usize, max: usize) -> Result<()> {
    if n <= max { Ok(()) } else { Err(Refusal::Limit) }
}

fn number(input: &mut Reader, max: usize) -> Result<usize> {
    let n = input.word32().ok_or(Refusal::Truncated)? as usize;
    limit(n, max)?;
    Ok(n)
}

fn array<'a, T>(
    input: &mut Reader<'a>,
    max: usize,
    minimum: usize,
    mut item: impl FnMut(&mut Reader<'a>) -> Result<T>,
) -> Result<Vec<T>> {
    let n = number(input, max)?;
    if n > input.0.len() / minimum {
        return Err(Refusal::Truncated);
    }
    (0..n).map(|_| item(input)).collect()
}

fn put(out: &mut Writer, value: &[u8], max: usize) -> Result<()> {
    limit(value.len(), max)?;
    limit(value.len(), u32::MAX as usize)?;
    out.bytes(value);
    Ok(())
}

fn put_optional(out: &mut Writer, value: Option<&[u8]>, max: usize) -> Result<()> {
    out.byte(value.is_some() as u8);
    if let Some(data) = value {
        put(out, data, max)?;
    }
    Ok(())
}

const PATH: usize = 4096;
pub const SOURCE: usize = 512 << 10;
const MODULE: usize = 1 << 20;
const MESSAGE: usize = 512;
