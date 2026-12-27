use std::{fs, time::Instant};
use telegram_wav_pcm::{Limits, decode_wav};
fn main() {
    let name = std::env::args().nth(1).unwrap();
    let x = fs::read(format!("{name}.wav")).unwrap();
    let e = fs::read(format!("{name}.expected")).unwrap();
    let mut out = vec![];
    for i in 0..15 {
        let start = Instant::now();
        let data = decode_wav(std::hint::black_box(&x), "wav", Limits::PLUGIN).unwrap();
        let ns = start.elapsed().as_nanos();
        assert_eq!(data, e);
        if i >= 3 {
            out.push(ns as f64 / 1e6)
        }
    }
    out.sort_by(f64::total_cmp);
    println!(
        "{name} rust median_ms={:.6} min={:.6} max={:.6} bytes={}",
        (out[5] + out[6]) / 2.,
        out[0],
        out[11],
        e.len()
    );
}
