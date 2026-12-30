use std::hint::black_box;
use std::time::Instant;

use update_delta::BinaryPatch;

const NEW_BYTES: usize = 16 << 20;

fn offset(value: i64) -> [u8; 8] {
    let mut data = value.unsigned_abs().to_le_bytes();
    if value < 0 {
        data[7] |= 0x80;
    }
    data
}

fn raw_patch(new_size: u64, controls: &[(i64, i64, i64)], diff: &[u8], extra: &[u8]) -> Vec<u8> {
    let mut control = Vec::with_capacity(controls.len() * 24);
    for (a, b, c) in controls {
        control.extend_from_slice(&offset(*a));
        control.extend_from_slice(&offset(*b));
        control.extend_from_slice(&offset(*c));
    }
    let mut patch = b"BSDIFN40".to_vec();
    patch.extend_from_slice(&offset(control.len() as i64));
    patch.extend_from_slice(&offset(diff.len() as i64));
    patch.extend_from_slice(&offset(new_size as i64));
    patch.extend_from_slice(&control);
    patch.extend_from_slice(diff);
    patch.extend_from_slice(extra);
    patch
}

fn mixed(seed: u64, len: usize) -> Vec<u8> {
    let mut state = seed;
    (0..len)
        .map(|_| {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (state >> 33) as u8
        })
        .collect()
}

fn main() {
    const ROUNDS: usize = 10;
    let old = mixed(1, NEW_BYTES);
    let new: Vec<u8> = old.iter().map(|byte| byte.wrapping_mul(31)).collect();
    let mut diff = Vec::with_capacity(NEW_BYTES);
    for (a, b) in old.iter().zip(&new) {
        diff.push(b.wrapping_sub(*a));
    }
    let patch = raw_patch(NEW_BYTES as u64, &[(NEW_BYTES as i64, 0, 0)], &diff, &[]);

    for _ in 0..2 {
        let patch = BinaryPatch::new(&patch, NEW_BYTES).unwrap();
        let mut out = Vec::new();
        patch.apply(&old, &mut out).unwrap();
        assert_eq!(out, new);
    }

    let mut times = Vec::with_capacity(ROUNDS);
    for _ in 0..ROUNDS {
        let patch = BinaryPatch::new(black_box(&patch), NEW_BYTES).unwrap();
        let mut out = Vec::new();
        let start = Instant::now();
        patch.apply(black_box(&old), &mut out).unwrap();
        times.push(start.elapsed().as_secs_f64());
        assert_eq!(out, new);
    }
    times.sort_by(f64::total_cmp);
    let median = times[ROUNDS / 2];
    let min = times[0];
    let max = times[ROUNDS - 1];
    println!("apply 16MiB diff: median_ms={:.2} min_ms={:.2} max_ms={:.2}", median * 1e3, min * 1e3, max * 1e3);
}