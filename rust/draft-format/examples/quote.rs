#![forbid(unsafe_code)]

use std::hint::black_box;
use std::time::Instant;
use telegram_draft_format::{Command, Kind, Mark, format};

fn main() {
    let mut args = std::env::args().skip(1);
    let n: usize = args.next().unwrap().parse().unwrap();
    let count: usize = args.next().unwrap().parse().unwrap();
    let text = format!("<{}>", vec!["ID | item"; n].join("\n"));
    let mut marks = Vec::with_capacity(n * 2);
    for i in 0..n {
        let start = 1 + 10 * i as isize;
        marks.push(Mark { kind: Kind::Bold, start, end: start + 2, payload: 0 });
        marks.push(Mark { kind: Kind::Url, start: start + 5, end: start + 9, payload: i });
    }
    marks.sort_by_key(|m| m.kind);
    let end = 10 * n as isize;
    let start = Instant::now();
    for _ in 0..count {
        let result = black_box(format(black_box(&text), black_box(&marks), 1..end, Command::Toggle(Kind::Quote)));
        assert!(result.text.starts_with("<\n") && result.text.ends_with("\n>"));
        assert_eq!(result.marks.len(), 2 * n + 1);
        assert_eq!(result.selection, 2..end + 1);
        assert_eq!(result.marks.last(), Some(&Mark { kind: Kind::Quote, start: 2, end: end + 1, payload: 0 }));
    }
    println!("{}", start.elapsed().as_secs_f64() * 1e6 / count as f64);
}
