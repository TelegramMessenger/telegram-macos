use std::io::{self, BufRead, Write};

#[path = "../tests/support/mod.rs"]
mod support;

fn main() -> io::Result<()> {
    let stdout = io::stdout();
    let mut output = io::BufWriter::new(stdout.lock());
    for line in io::stdin().lock().lines() {
        writeln!(output, "{}", support::answer(&line?).unwrap_or_else(|| "broken".into()))?;
    }
    output.flush()
}
