use std::io::{Read, Write};

fn main() {
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input).unwrap();
    if std::env::args().nth(1).as_deref() == Some("time") {
        let mut best = u128::MAX;
        for _ in 0..25 {
            let start = std::time::Instant::now();
            let files = telegram_studio_snapshot::decode(std::hint::black_box(&input));
            assert!(std::hint::black_box(files).is_some());
            best = best.min(start.elapsed().as_nanos());
        }
        println!("{:.1}", best as f64 / 1000.0);
        return;
    }
    let mut rest = input.as_slice();
    let mut output = Vec::new();
    while let Some((length, after)) = rest.split_first_chunk::<4>() {
        let (bytes, after) = after.split_at(u32::from_le_bytes(*length) as usize);
        rest = after;
        match telegram_studio_snapshot::decode(bytes) {
            None => output.extend(u32::MAX.to_le_bytes()),
            Some(files) => {
                output.extend((files.len() as u32).to_le_bytes());
                for (path, data) in files {
                    for part in [path.as_bytes(), data] {
                        output.extend((part.len() as u32).to_le_bytes());
                        output.extend(part);
                    }
                }
            }
        }
    }
    std::io::stdout().write_all(&output).unwrap();
}
