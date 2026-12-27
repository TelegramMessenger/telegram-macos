#[path = "../tests/common/mod.rs"]
mod common;
use std::hint::black_box;
use std::io;
use std::time::Instant;

fn main() {
    let rounds = std::env::args().nth(1).map(|s| s.parse::<usize>().unwrap());
    for line in io::stdin().lines() {
        let line = line.unwrap();
        let case = common::parse(&line);
        if let Some(rounds) = rounds {
            let start = Instant::now();
            for _ in 0..rounds {
                black_box(black_box(&case).run());
            }
            println!("{}", start.elapsed().as_secs_f64() * 1e6 / rounds as f64);
        } else {
            println!("{}", case.answer());
        }
    }
}
