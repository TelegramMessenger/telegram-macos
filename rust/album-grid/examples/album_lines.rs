use std::hint::black_box;
use std::io::{BufRead, Write};
use std::time::Instant;
use telegram_album_grid::grid;

#[path = "../tests/text/mod.rs"]
mod text;

fn main() {
    let rounds: usize = std::env::args().nth(1).map_or(0, |n| n.parse().unwrap());
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        let line = line.unwrap();
        let (sizes, options) = text::case(&line);
        let count = sizes.len();
        if rounds > 0 {
            let mut times = Vec::new();
            for _ in 0..15 {
                let start = Instant::now();
                for _ in 0..rounds {
                    black_box(grid(black_box(&sizes), options));
                }
                times.push(start.elapsed().as_secs_f64() * 1e6 / rounds as f64);
            }
            times.sort_by(f64::total_cmp);
            writeln!(out, "{count} {:.3}", times[7]).unwrap();
            continue;
        }
        writeln!(out, "{}", text::answer(&sizes, options)).unwrap();
    }
}
