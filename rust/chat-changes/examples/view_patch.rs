#![forbid(unsafe_code)]

use std::io::{self, BufRead, Write};

#[path = "../tests/view_patch_line.rs"]
mod line;

fn main() -> io::Result<()> {
    let mut out = io::stdout().lock();
    for input in io::stdin().lock().lines() {
        writeln!(out, "{}", line::answer(&input?))?;
    }
    Ok(())
}
