//! One picture per line: the side, a space, the alpha of every pixel in hex.

use std::fmt::Write as _;
use std::io::{BufRead, Write as _};
use telegram_sticker_outline::trace;

fn main() {
    let mut stdout = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines() {
        let line = line.expect("a line");
        let (side, alpha) = line.split_once(' ').expect("side and alpha");
        let rgba: Vec<u8> = (0..alpha.len() / 2)
            .flat_map(|at| [0, 0, 0, u8::from_str_radix(&alpha[at * 2..at * 2 + 2], 16).expect("hex")])
            .collect();
        let mut out = String::new();
        match trace(&rgba, side.parse().expect("a side")) {
            None => out.push('-'),
            Some(points) => {
                for point in points {
                    let _ = write!(out, "{:016x}{:016x};", point.x.to_bits(), point.y.to_bits());
                }
            }
        }
        writeln!(stdout, "{out}").expect("stdout");
    }
}
