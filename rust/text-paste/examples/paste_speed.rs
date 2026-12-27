#![forbid(unsafe_code)]

#[path = "../tests/common/mod.rs"]
mod common;

use std::hint::black_box;
use std::time::Instant;
use telegram_text_paste::{Run, paste};

fn main() {
    let mut args = std::env::args().skip(1);
    let count: usize = args.next().unwrap().parse().unwrap();
    let repeats: usize = args.next().unwrap().parse().unwrap();
    let lines: Vec<_> = (1..=count).map(|i| (format!("Reference {i}"), format!("https://example.org/{i}"))).collect();
    let mut runs = Vec::with_capacity(4 * count);
    for (title, url) in &lines {
        runs.extend([
            Run { text: title, link: Some(url), ..Run::default() },
            Run { text: " from ", italic: true, ..Run::default() },
            Run { text: "the illustrated guide to Telegram chats.", bold: true, underline: true, ..Run::default() },
            Run { text: "\n", ..Run::default() },
        ]);
    }
    let warm = paste(&runs);
    assert_eq!(warm.styles.len(), count * 4);
    if repeats == 0 {
        println!("{}", common::answer(&warm));
        return;
    }
    let start = Instant::now();
    let mut check = 0;
    for _ in 0..repeats {
        let p = black_box(paste(black_box(&runs)));
        check += p.text.len() + p.styles.len();
    }
    let elapsed = start.elapsed();
    assert_eq!(check, repeats * (warm.text.len() + warm.styles.len()));
    println!("{} {}", warm.text.len(), elapsed.as_secs_f64() * 1e3 / repeats as f64);
}
