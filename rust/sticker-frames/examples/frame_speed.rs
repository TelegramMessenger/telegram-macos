use std::error::Error;
use std::hint::black_box;
use std::time::Instant;
use telegram_sticker_frames::{Reuse, decode, encode};

fn main() -> Result<(), Box<dyn Error>> {
    let arguments: Vec<String> = std::env::args().collect();
    let [_, mode, path, rounds] = &arguments[..] else { return Err("mode, file, rounds".into()) };
    let rounds: usize = rounds.parse()?;
    let file = std::fs::read(path)?;
    let size = u32::from_le_bytes(*file.first_chunk().ok_or("size")?) as usize;
    let frames: Vec<&[u8]> = file[8..].chunks_exact(size).collect();
    let stored: Vec<Vec<u8>> = frames.iter().filter_map(|frame| encode(frame, size)).collect();
    let (mut target, mut reuse) = (vec![0; size], Reuse::new(true));
    let mut best = vec![f64::INFINITY; frames.len()];
    let mut total = 0.0;
    for _ in 0..rounds {
        for (index, (&frame, stored)) in frames.iter().zip(&stored).enumerate() {
            if mode == "reuse" {
                reuse.read(0, None, Some(stored), |_| Some(()));
            }
            let start = Instant::now();
            match mode.as_str() {
                "encode" => assert!(black_box(encode(black_box(frame), size)).is_some()),
                "decode" => assert!(decode(black_box(stored), &mut target)),
                _ => assert!(reuse.read(1, Some(0), Some(black_box(stored)), |_| None::<()>).is_some()),
            }
            let time = start.elapsed().as_nanos() as f64 / 1000.0;
            total += time;
            best[index] = best[index].min(time);
        }
    }
    let mean = total / (rounds * frames.len()).max(1) as f64;
    for (frame, stored) in frames.iter().zip(&stored) {
        assert!(decode(stored, &mut target) && target == *frame);
    }
    best.sort_by(f64::total_cmp);
    let hash = stored
        .iter()
        .flatten()
        .fold(0xcbf2_9ce4_8422_2325u64, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3));
    println!(
        "{mode} {} frames mean {mean:.2} median {:.2} worst {:.2} us hash {hash:x}",
        frames.len(),
        best[frames.len() / 2],
        best[frames.len() - 1]
    );
    Ok(())
}
