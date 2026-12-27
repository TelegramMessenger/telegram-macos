#[path = "../tests/common/mod.rs"]
mod common;
use std::io::{self, BufRead, Write};
use std::time::Instant;
use telegram_compact_rows::{Range, Tracks};

fn bench() {
    for count in [8, 1024] {
        let loops = 400000 / count;
        let mut tracks = Tracks::default();
        tracks.begin(0, 0.0);
        let window = tracks.update(0, &"x".repeat(count * 16), 0.0, str::eq).unwrap();
        let ranges: Vec<_> = (0..count).map(|i| Range { location: i as i64 * 16, length: 16 }).collect();
        let mut times = [0.0; 11];
        let mut sum = 0;
        for time in &mut times {
            let start = Instant::now();
            for i in 0..loops {
                for item in window.blocks(&ranges, (i % 250) as f64 / 1000.0).unwrap() {
                    sum += item.map_or(-1, |r| r.from);
                }
            }
            *time = start.elapsed().as_nanos() as f64 / loops as f64;
        }
        times.sort_by(f64::total_cmp);
        println!("{count} {} {sum}", times[5]);
    }
}

fn main() {
    if std::env::args().nth(1).as_deref() == Some("bench") {
        return bench();
    }
    let mut out = io::BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        writeln!(out, "{}", common::answer(&line.unwrap())).unwrap();
    }
}
