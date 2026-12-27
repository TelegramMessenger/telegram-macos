#[path = "../tests/common/mod.rs"]
mod common;
use std::io::{self, BufRead, Write};
use std::time::Instant;
use telegram_qr_placement::Drift;
fn main() {
    if std::env::args().len() > 1 {
        for n in [1, 120] {
            let loops = 120000 / n;
            let mut times = [0.0; 11];
            let mut sum = 0.0;
            for time in &mut times {
                let mut d = Drift::default();
                let start = Instant::now();
                for i in 0..loops {
                    sum += d.path((i % 2) as f64 * n as f64 / 60.0)[0];
                }
                *time = start.elapsed().as_nanos() as f64 / loops as f64;
            }
            times.sort_by(f64::total_cmp);
            println!("{n} {} {sum}", times[5]);
        }
        return;
    }
    let mut out = io::BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        writeln!(out, "{}", common::answer(&line.unwrap())).unwrap();
    }
}
