#[path = "../tests/common/mod.rs"]
mod common;

use std::error::Error;
use std::io::{Read, Write, stdin, stdout};

fn main() -> Result<(), Box<dyn Error>> {
    let mut input = String::new();
    stdin().read_to_string(&mut input)?;
    stdout().lock().write_all(common::run(&input)?.as_bytes())?;
    Ok(())
}
