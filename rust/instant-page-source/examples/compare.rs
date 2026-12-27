#[path = "../tests/common/mod.rs"]
mod common;
use std::{
    hint::black_box,
    io::{self, BufRead, Write},
    time::Instant,
};

fn main() -> io::Result<()> {
    if std::env::args().nth(1).as_deref() == Some("bench") {
        for count in [50, 500] {
            let blocks: Vec<_> = (0..count).map(|i| common::make(3199 + i * 113)).collect();
            let media = common::media(31);
            let mut total = 0;
            let mut times = vec![];
            let iterations = 10000 / count;
            for _ in 0..8 {
                let start = Instant::now();
                for _ in 0..iterations {
                    total +=
                        black_box(telegram_instant_page_source::document(&blocks, &media, true).unwrap()).blocks.len();
                }
                times.push(start.elapsed().as_secs_f64() * 1e6 / iterations as f64);
            }
            times[1..].sort_by(f64::total_cmp);
            println!("{count} {total} {}", times[4]);
        }
    } else {
        let mut out = io::BufWriter::new(io::stdout().lock());
        for line in io::stdin().lock().lines() {
            writeln!(out, "{}", common::answer(line?.parse().expect("case number")))?;
        }
    }
    Ok(())
}
