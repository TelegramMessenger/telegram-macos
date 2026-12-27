use std::hint::black_box;
use std::io::{BufRead, Write};
use std::time::Instant;

#[path = "../tests/key_text/mod.rs"]
mod key_text;

fn main() {
    let rounds: usize = std::env::args().nth(1).map_or(0, |n| n.parse().unwrap());
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        let case = key_text::case(&line.unwrap());
        if rounds == 0 {
            writeln!(out, "{}", key_text::answer(&case)).unwrap();
            continue;
        }
        let mut times = Vec::new();
        for _ in 0..15 {
            let start = Instant::now();
            for _ in 0..rounds {
                black_box(key_text::run(black_box(&case)));
            }
            times.push(start.elapsed().as_secs_f64() * 1e6 / rounds as f64);
        }
        times.sort_by(f64::total_cmp);
        writeln!(out, "{:.2}", times[7]).unwrap();
    }
}
