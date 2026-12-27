#[path = "../tests/common/mod.rs"]
mod common;
use common::*;
use std::hint::black_box;

fn main() {
    let count = std::env::args().nth(1);
    let (total, rows) = if count.is_some() { (31, 24) } else { (431, 400) };
    let names: Vec<_> = (0..total).map(|i| i.to_string()).collect();
    let catalog = entries(&names[..rows]);
    let index = lookup(&catalog);
    if let Some(count) = count {
        for n in 0..count.parse().unwrap() {
            println!("{n} => {}", answer(&names, &index, n));
        }
    } else {
        for len in [20, 400] {
            let p = parts(16, len);
            let list = hits(&names, &p, 16);
            let mut times = vec![];
            let runs = 20000 / len;
            for _ in 0..11 {
                let start = std::time::Instant::now();
                for _ in 0..runs {
                    black_box(index.reply("query", black_box(&terms(16)), black_box(&list), |_| 5786).unwrap());
                }
                times.push(start.elapsed().as_nanos() / runs as u128);
            }
            times.sort_unstable();
            println!("{len} hits {} ns", times[5]);
        }
    }
}
