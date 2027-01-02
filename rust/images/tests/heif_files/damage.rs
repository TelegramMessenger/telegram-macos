use std::time::{Duration, Instant};

use crate::writer::{aperture, tiles};
use crate::{sample, shown, turn};

#[test]
fn every_cut_and_twenty_thousand_damaged_files_end_without_harm() {
    let mut built = tiles(4, 3, 2000, 1500, 512);
    built.properties.extend([turn(1), aperture(1400, 1900, 0, 0)]);
    built.items[12].properties.extend([4, 5]);
    let [large, alpha, turned, av1] = ["alpha-large.heic", "alpha.heic", "p3-turned.heic", "alpha.avif"].map(sample);
    let seeds = [large, alpha, turned, av1, built.written()];
    for seed in &seeds {
        assert!(shown(seed).is_some());
        for length in 0..seed.len() {
            shown(&seed[..length]);
        }
    }
    let mut state = 0x9e37_79b9_7f4a_7c15_u64;
    let mut random = |below: usize| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state % below as u64) as usize
    };
    let started = Instant::now();
    let mut read = 0;
    for round in 0..20_000 {
        let mut bytes = seeds[round % seeds.len()].clone();
        for _ in 0..=random(8) {
            let at = random(bytes.len() - 4);
            match random(3) {
                0 => bytes[at] = random(256) as u8,
                1 => bytes[at..at + 4].fill(0xff),
                _ => bytes[at..at + 4].copy_from_slice(&[0, 0, 0, random(12) as u8]),
            }
        }
        let Some(picture) = shown(&bytes) else { continue };
        read += 1;
        assert!(picture.width > 0 && picture.height > 0 && picture.width * picture.height <= 100_000_000);
        assert!((1..=8).contains(&picture.orientation));
    }
    assert!(read > 0);
    assert!(started.elapsed() < Duration::from_secs(60));
}
