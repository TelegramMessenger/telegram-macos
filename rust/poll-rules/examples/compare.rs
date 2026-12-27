#[path = "../tests/line.rs"]
mod line;

use std::io::{self, BufRead, BufWriter, Write};

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let repeat = if std::env::args().any(|word| word == "time") { 20_000 } else { 0 };
    for request in io::stdin().lock().lines() {
        writeln!(out, "{}", line::answer(&request?, repeat))?;
    }
    Ok(())
}
