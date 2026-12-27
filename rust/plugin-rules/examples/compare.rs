mod common;

use std::io;
use std::time::Instant;
use telegram_plugin_rules::payments;

fn main() {
    if let Some(size) = std::env::args().nth(1) {
        let n = size.parse::<usize>().unwrap();
        let links: Vec<_> = (0..n).map(|i| format!("https://t.me/invoice/order_{i}")).collect();
        let rounds = 65536 / n;
        let mut bytes = 0;
        let start = Instant::now();
        for _ in 0..rounds {
            for link in &links {
                bytes += payments::slug(std::hint::black_box(link)).unwrap().len();
            }
        }
        println!("{} {}", start.elapsed().as_nanos() / rounds as u128, bytes);
    } else {
        for line in io::stdin().lines() {
            println!("{}", common::answer(&line.unwrap()));
        }
    }
}
