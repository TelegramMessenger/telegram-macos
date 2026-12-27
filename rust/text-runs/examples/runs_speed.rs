#![forbid(unsafe_code)]

#[path = "../tests/cases/mod.rs"]
mod cases;

use std::hint::black_box;
use std::time::Instant;
use telegram_text_runs::runs;

fn main() -> Result<(), &'static str> {
    let mut args = std::env::args().skip(1);
    let kind = args.next().unwrap_or_else(|| "code".into());
    let n = args.next().map(|s| s.parse()).transpose().map_err(|_| "invalid size")?.unwrap_or(4095);
    let count = args.next().map(|s| s.parse::<u32>()).transpose().map_err(|_| "invalid count")?.unwrap_or(100);
    let key = format!("{kind} {n} ");
    let expected = include_str!("../tests/swift.txt")
        .lines()
        .find(|line| line.starts_with(&key))
        .ok_or("choose a case from tests/swift.txt")?;
    let join = || runs(black_box(&cases::message(&kind, black_box(n))));
    let check = join();
    assert_eq!(format!("{kind} {n} {} {:x}", check.len(), cases::hash(&check)), expected);
    drop(check);
    let start = Instant::now();
    for _ in 0..count {
        black_box(cases::hash(&join()));
    }
    println!("{} {}", start.elapsed().as_nanos(), expected);
    Ok(())
}
