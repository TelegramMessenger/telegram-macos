use std::time::Instant;
use telegram_shared_links::{Kind, Mark, links};

fn peak() -> usize {
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = status.lines().find(|line| line.starts_with("VmHWM"));
    line.and_then(|line| line.split_whitespace().nth(1)?.parse().ok()).unwrap_or(0)
}

fn main() {
    let one = "see www.example.org/page?q=1 and more ✨ ";
    let units = one.encode_utf16().count() as i64;
    let all = [(50, 1), (50, 100), (500, 1), (500, 100)];
    let only_longest = std::env::args().len() > 1;
    for &(messages, count) in &all[if only_longest { 3 } else { 0 }..] {
        let text = one.repeat(count);
        let marks: Vec<Mark> =
            (0..count as i64).map(|at| Mark { start: at * units + 4, end: at * units + 27, kind: Kind::Url }).collect();
        let before = peak();
        let mut times: Vec<f64> = (0..9)
            .map(|_| {
                let start = Instant::now();
                let mut total = 0;
                for _ in 0..messages {
                    let found = links(std::hint::black_box(&text), &marks);
                    total += found.len();
                }
                assert!(std::hint::black_box(total) > 0);
                start.elapsed().as_secs_f64() * 1000.0
            })
            .collect();
        times.sort_by(f64::total_cmp);
        println!(
            "links messages={messages} marks={count} utf16={} median={:.3} ms peak {} KB",
            text.encode_utf16().count(),
            times[4],
            peak() - before
        );
    }
}
