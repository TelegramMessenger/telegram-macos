use std::io::{self, BufRead, Write};
use std::time::Instant;
use update_delta::BinaryPatch;

fn digest(bytes: &[u8]) -> u64 {
    let mut value = 0xcbf2_9ce4_8422_2325_u64;
    let (words, rest) = bytes.as_chunks::<8>();
    for word in words {
        value = (value ^ u64::from_le_bytes(*word)).wrapping_mul(0x100_0000_01b3);
        value ^= value >> 29;
    }
    for &byte in rest {
        value = (value ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3);
    }
    value
}

fn answer(old: &[u8], patch: &[u8], output: &mut Vec<u8>) -> bool {
    output.clear();
    BinaryPatch::new(patch, 1 << 27).is_ok_and(|patch| patch.apply(old, output).is_ok())
}

fn main() -> io::Result<()> {
    let times: usize = std::env::args()
        .nth(1)
        .and_then(|word| word.parse().ok())
        .unwrap_or(0);
    let mut out = io::stdout().lock();
    let mut output = Vec::new();
    for line in io::stdin().lock().lines() {
        let line = line?;
        let (old, patch) = line.split_once(' ').ok_or(io::ErrorKind::InvalidInput)?;
        let (old, patch) = (std::fs::read(old)?, std::fs::read(patch)?);
        if times == 0 {
            let done = answer(&old, &patch, &mut output);
            writeln!(out, "{done} {} {:x}", output.len(), digest(&output))?;
            continue;
        }
        let mut taken: Vec<f64> = (0..times)
            .map(|_| {
                let start = Instant::now();
                std::hint::black_box(answer(&old, &patch, &mut output));
                start.elapsed().as_secs_f64() * 1e3
            })
            .collect();
        taken.sort_by(f64::total_cmp);
        writeln!(out, "{:.1}", taken[times / 2])?;
    }
    Ok(())
}
