#[path = "../tests/line.rs"]
mod line;

use std::io::{self, BufRead, BufWriter, Write};

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let repeat = if std::env::args().any(|word| word == "time") { 200 } else { 0 };
    let sets = std::env::var("CLASSES").ok().and_then(|path| std::fs::read_to_string(path).ok());
    let platform = line::Recorded::read(sets.as_deref().unwrap_or(include_str!("../tests/classes.txt")));
    for request in io::stdin().lock().lines() {
        writeln!(out, "{}", line::answer(&request?, repeat, &platform))?;
    }
    Ok(())
}
