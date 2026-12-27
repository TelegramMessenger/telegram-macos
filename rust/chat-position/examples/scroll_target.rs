#![forbid(unsafe_code)]

use std::io::{self, BufRead, Write};

#[path = "../tests/scroll_target_line.rs"]
mod line;

fn main() -> io::Result<()> {
    let mut out = io::stdout().lock();
    for input in io::stdin().lock().lines() {
        writeln!(out, "{}", line::answer(&input?))?;
    }
    Ok(())
}
