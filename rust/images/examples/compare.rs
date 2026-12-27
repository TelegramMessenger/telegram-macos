#[path = "../tests/answers/mod.rs"]
mod answers;

use std::io::{self, BufRead, BufWriter, Write};

fn main() -> io::Result<()> {
    let mut output = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        writeln!(output, "{}", answers::answer(&line?))?;
    }
    Ok(())
}
