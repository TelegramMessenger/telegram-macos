#[path = "../tests/support/mod.rs"]
mod support;

use std::io::{self, Write};

fn main() -> io::Result<()> {
    let mut out = io::BufWriter::new(io::stdout().lock());
    for line in io::stdin().lines() {
        writeln!(out, "{}", support::answer(&line?))?;
    }
    out.flush()
}
