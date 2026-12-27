use std::time::Instant;
use telegram_music_beats::{Beats, Features, HOP};

const RATE: usize = 44100;
const SECONDS: usize = 240;

fn middle(kind: &str, mut work: impl FnMut() -> f64) {
    let mut times = [(); 7].map(|_| work());
    times.sort_by(f64::total_cmp);
    println!("{kind}: least {:.3} ms, middle {:.3} ms", times[0], times[3]);
}

fn milliseconds(work: impl FnOnce()) -> f64 {
    let start = Instant::now();
    work();
    start.elapsed().as_secs_f64() * 1000.0
}

fn main() {
    let beat = RATE * 60 / 124;
    let mut noise = 1u32;
    let mut sample = |index: usize| {
        noise = noise.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        let left = beat.saturating_sub(index % beat * 4) * 20000 / beat;
        let wave = (index * 220 / RATE % 2 * 2) as i32 - 1;
        (wave * left as i32 + (noise >> 20) as i32 - 2048) as i16
    };
    let sound: Vec<i16> = (0..SECONDS * RATE).map(&mut sample).flat_map(|sample| [sample; 2]).collect();
    let mut frames = Vec::new();
    middle("240 s of sound", || {
        let mut features = Features::new(RATE as f64).unwrap();
        frames.clear();
        milliseconds(|| sound.chunks(8192).for_each(|part| frames.extend(features.append_whole(part, 2))))
    });
    let mut beats = Beats::new(RATE as f64 / HOP as f64);
    let mut fits: Vec<f64> = frames.chunks(8).map(|frames| milliseconds(|| beats.append(frames))).collect();
    fits.sort_by(f64::total_cmp);
    let fits = &fits[fits.len() - SECONDS + 10..];
    println!("a fit, once a second: middle {:.3} ms, longest {:.3} ms", fits[fits.len() / 2], fits[fits.len() - 1]);
    println!("tempo {:?}", beats.tempo());
}
