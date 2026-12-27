#![forbid(unsafe_code)]

#[path = "../tests/common/outgoing.rs"]
mod outgoing;

use std::hint::black_box;
use std::io;
use std::time::Instant;

fn main() {
    let count: usize = std::env::args().nth(1).unwrap().parse().unwrap();
    for line in io::stdin().lines() {
        let line = line.unwrap();
        let (bytes, records, expected) = outgoing::load(&line);
        let result = outgoing::describe(outgoing::assemble(&bytes, &records));
        assert_eq!(result, expected);
        if count == 0 {
            println!("{result}");
            continue;
        }
        let start = Instant::now();
        for _ in 0..count {
            black_box(outgoing::assemble(black_box(&bytes), black_box(&records)));
        }
        println!("{}", start.elapsed().as_secs_f64() * 1e6 / count as f64);
    }
}
