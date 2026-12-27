use std::io::{BufRead, Write};

#[path = "../tests/common/mod.rs"]
mod common;

fn main() {
    let short = std::env::args().nth(1).as_deref() == Some("short");
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        let line = line.expect("a line");
        writeln!(out, "{}", common::answer(&line, short)).expect("an answer");
    }
}
