#![forbid(unsafe_code)]
#[path = "../tests/common/mod.rs"]
mod common;
use telegram_windows_capture_devices::{AudioDevice, normalized_guid, role_timestamp, sample_rate};
fn main() {
    if let Some(n) = std::env::args().nth(1) {
        let n = n.parse::<usize>().unwrap();
        let data = [1, 0, 0, 0, 0, 0, 0, 0];
        let blob = [65, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 187, 0, 0];
        let rows: Vec<_> = (0..n).map(|i| format!("{{12345678-ABCD-4321-ACDE-1234567890{i:02}}}")).collect();
        let start = std::time::Instant::now();
        let mut sum = 0;
        for _ in 0..20000 / n {
            for raw in std::hint::black_box(&rows) {
                let row =
                    AudioDevice { description: Some("@device;Monitor"), adapter: Some("HDMI"), ..Default::default() };
                let name = row.friendly_name(normalized_guid(raw).unwrap(), &common::contains);
                sum += role_timestamp(std::hint::black_box(&data))
                    + u64::from(sample_rate(std::hint::black_box(&blob)).unwrap())
                    + name.len() as u64;
            }
        }
        println!("{n} {sum} {}", start.elapsed().as_secs_f64() * 1000.0 / (20000 / n) as f64);
    } else {
        for seed in 0..200000 {
            println!("{seed}|{}", common::answer(seed))
        }
    }
}
