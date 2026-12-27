#[path = "../tests/common/mod.rs"]
mod common;

use std::hint::black_box;
use std::io::{self, BufRead};
use std::time::Instant;
use telegram_wallet_rules::recovery::words;

fn main() {
    if std::env::args().nth(1).as_deref() == Some("bench") {
        for size in [12, 240] {
            let text: String = (1..=size).rev().map(|i| format!("{i}. WORD{i}\n")).collect();
            let repeats = 12000 / size;
            let mut times = Vec::new();
            for _ in 0..11 {
                let start = Instant::now();
                let mut count = 0;
                for _ in 0..repeats {
                    let result = words(black_box(&text)).unwrap();
                    count += result.iter().map(String::len).sum::<usize>();
                }
                times.push(start.elapsed().as_nanos() / repeats as u128);
                assert_eq!(count, repeats * (1..=size).map(|i| format!("word{i}").len()).sum::<usize>());
            }
            times.sort_unstable();
            println!("{size} words {} ns", times[5]);
        }
        return;
    }
    for line in io::stdin().lock().lines().map_while(Result::ok) {
        match common::answer(&line) {
            Ok(answer) => println!("{answer}"),
            Err(reason) => println!("!{reason:?}"),
        }
    }
}
