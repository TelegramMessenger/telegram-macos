use std::time::Instant;
use telegram_chart_columns::read;

fn chart(points: i64, lines: i64) -> String {
    let list = |values: Vec<i64>| values.iter().map(i64::to_string).collect::<Vec<_>>().join(",");
    let stamps = (0..points).map(|i| 1_700_000_000_000 + i * 86_400_000).collect();
    let mut columns = vec![format!("[\"x\",{}]", list(stamps))];
    let mut types = vec!["\"x\":\"x\"".to_owned()];
    let (mut names, mut colors) = (Vec::new(), Vec::new());
    for line in 0..lines {
        let values = (0..points).map(|i| (i * 7919 + line * 31) % 100_003).collect();
        columns.push(format!("[\"y{line}\",{}]", list(values)));
        types.push(format!("\"y{line}\":\"line\""));
        names.push(format!("\"y{line}\":\"Line {line}\""));
        colors.push(format!("\"y{line}\":\"BLUE#3497ed\""));
    }
    format!(
        "{{\"columns\":[{}],\"types\":{{{}}},\"names\":{{{}}},\"colors\":{{{}}}}}",
        columns.join(","),
        types.join(","),
        names.join(","),
        colors.join(",")
    )
}

fn peak() -> usize {
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = status.lines().find(|line| line.starts_with("VmHWM"));
    line.and_then(|line| line.split_whitespace().nth(1)?.parse().ok()).unwrap_or(0)
}

fn main() {
    let all = [(30, 2), (365, 4), (1000, 8), (10_000, 10)];
    let only_longest = std::env::args().len() > 1;
    for &(points, lines) in &all[if only_longest { 3 } else { 0 }..] {
        let text = chart(points, lines);
        let before = peak();
        let mut times: Vec<f64> = (0..15)
            .map(|_| {
                let start = Instant::now();
                let found = std::hint::black_box(read(std::hint::black_box(&text)));
                let time = start.elapsed().as_secs_f64() * 1000.0;
                assert_eq!(found.map(|chart| chart.x.len()), Some(points as usize));
                time
            })
            .collect();
        times.sort_by(f64::total_cmp);
        println!(
            "chart points={points} lines={lines} bytes={} median={:.3} ms peak above input {} MB",
            text.len(),
            times[7],
            (peak() - before) / 1024
        );
    }
}
