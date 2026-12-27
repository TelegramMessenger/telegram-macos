//! Reads one case a line from standard input and prints the answers, for `compare.py`.
use std::io::{BufRead, Write};

#[path = "../tests/common/mod.rs"]
mod common;

fn main() {
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        writeln!(out, "{}", common::answer(&line.unwrap())).unwrap();
    }
}
