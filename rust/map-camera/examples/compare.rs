#[path = "../tests/common/mod.rs"]
mod common;

use std::io::{BufRead, Write, stdin, stdout};

fn main() -> std::io::Result<()> {
    let mut out = stdout().lock();
    for line in stdin().lock().lines() {
        writeln!(out, "{}", common::answer(&line?))?;
    }
    Ok(())
}
