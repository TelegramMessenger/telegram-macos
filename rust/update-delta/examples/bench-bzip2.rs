use std::hint::black_box;
use std::time::Instant;

use update_delta::Bzip2Decoder;

const SAMPLE: &[u8] = include_bytes!("content.bin.bz2");
const OUTPUT_BYTES: usize = 8_320_000;

fn decode() -> Vec<u8> {
    let mut decoder = Bzip2Decoder::new(SAMPLE).expect("sample decodes");
    let mut output = vec![0u8; OUTPUT_BYTES];
    decoder.read_exact(black_box(&mut output)).expect("sample fills the output");
    output
}

fn main() {
    const ROUNDS: usize = 20;
    let expected = decode();

    for _ in 0..2 {
        let output = decode();
        assert_eq!(output, expected);
    }

    let mut times = Vec::with_capacity(ROUNDS);
    for _ in 0..ROUNDS {
        let mut decoder = Bzip2Decoder::new(SAMPLE).expect("sample decodes");
        let mut output = vec![0u8; OUTPUT_BYTES];
        let start = Instant::now();
        decoder.read_exact(black_box(&mut output)).expect("sample fills the output");
        times.push(start.elapsed().as_secs_f64());
        assert_eq!(output, expected);
    }
    times.sort_by(f64::total_cmp);
    let median = times[ROUNDS / 2];
    let min = times[0];
    let max = times[ROUNDS - 1];
    println!(
        "bzip2 {OUTPUT_BYTES} bytes: median_ms={:.3} min_ms={:.3} max_ms={:.3} mbps={:.0}",
        median * 1e3, min * 1e3, max * 1e3, OUTPUT_BYTES as f64 / median / 1e6
    );
}