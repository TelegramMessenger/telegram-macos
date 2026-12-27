use std::time::Instant;

fn number(bytes: &mut &[u8]) -> usize {
    let (head, rest) = bytes.split_first_chunk::<4>().expect("a number");
    *bytes = rest;
    u32::from_le_bytes(*head) as usize
}

fn blob<'a>(bytes: &mut &'a [u8]) -> &'a [u8] {
    let length = number(bytes);
    let (head, rest) = bytes.split_at(length);
    *bytes = rest;
    head
}

fn files<'a>(bytes: &mut &'a [u8]) -> Vec<(&'a str, &'a [u8])> {
    (0..number(bytes)).map(|_| (std::str::from_utf8(blob(bytes)).expect("a path"), blob(bytes))).collect()
}

fn status(key: &str) -> usize {
    let text = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = text.lines().find(|line| line.starts_with(key));
    line.and_then(|line| line.split_whitespace().nth(1)).and_then(|value| value.parse().ok()).unwrap_or(0)
}

fn main() {
    let path = std::env::args().nth(1).expect("a file of one case");
    let input = std::fs::read(&path).expect("the file");
    let mut bytes = input.as_slice();
    let (old, new) = (files(&mut bytes), files(&mut bytes));
    let base = status("VmRSS");
    let mut size = 0;
    let mut times: Vec<f64> = (0..7)
        .map(|_| {
            let start = Instant::now();
            size = std::hint::black_box(telegram_source_diff::unified(&old, &new)).map_or(0, |text| text.len());
            start.elapsed().as_secs_f64() * 1e3
        })
        .collect();
    times.sort_by(f64::total_cmp);
    let peak = status("VmHWM").saturating_sub(base);
    println!("{path} median {:.2} ms, worst {:.2} ms, peak +{peak} KiB, output {size} bytes", times[3], times[6]);
}
