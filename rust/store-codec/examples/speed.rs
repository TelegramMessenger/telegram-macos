use std::hint::black_box;
use std::time::Instant;
use telegram_store_codec::{Limits, decode, decode_blob, encode};

fn time(work: impl Fn()) -> f64 {
    let mut times: Vec<f64> = (0..9)
        .map(|_| {
            let start = Instant::now();
            work();
            start.elapsed().as_secs_f64() * 1000.0
        })
        .collect();
    times.sort_by(f64::total_cmp);
    times[4]
}

fn main() {
    let limits = Limits {
        max_keys: 5000,
        max_key_bytes: 256,
    };
    for path in std::env::args().skip(1) {
        let data = std::fs::read(&path).unwrap();
        let entry = decode_blob(&data, limits).unwrap().swap_remove(0);
        let one = &data[entry.bytes.clone()];
        println!(
            "{} bytes: store {:.3} ms, value read {:.3} ms, value write {:.3} ms",
            data.len(),
            time(|| drop(black_box(decode_blob(black_box(&data), limits)))),
            time(|| drop(black_box(decode(black_box(one))))),
            time(|| drop(black_box(encode(black_box(&entry.value), usize::MAX)))),
        );
    }
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    status
        .lines()
        .filter(|line| line.starts_with("VmHWM"))
        .for_each(|line| println!("{line}"));
}
