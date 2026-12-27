#[path = "../tests/common/mod.rs"]
mod common;
use std::hint::black_box;
use telegram_app_manifest::*;

fn measure(name: &str, runs: usize, mut run: impl FnMut() -> usize) {
    let mut times = vec![];
    for _ in 0..11 {
        let start = std::time::Instant::now();
        for _ in 0..runs {
            black_box(run());
        }
        times.push(start.elapsed().as_nanos() / runs as u128);
    }
    times.sort_unstable();
    println!("{name} {} ns", times[5]);
}

fn main() {
    if std::env::args().nth(1).is_some() {
        for n in [0, 900] {
            let json = format!(
                r#"{{"id":"org.chat","title":"Chats","permissions":["messages.read","chats.read"{}]}}"#,
                r#","chats.read""#.repeat(n)
            );
            measure(&format!("manifest {}", json.len()), 500, || {
                Manifest::parse(black_box(json.as_bytes()), common::ALLOWED).unwrap().permissions.len()
            });
        }
        for size in [1024, 3 << 20] {
            let data = loom_asset_values::store(&[7, 0], false, loom_asset_values::Limits::STORE_REGISTRY).unwrap();
            let fields = loom_asset_values::decode(&data, loom_asset_values::Limits::STORE_REGISTRY).unwrap();
            let bytes = encode(Message::ALL[1], fields, &vec![1; size]).unwrap();
            measure(&format!("frame {size}"), if size == 1024 { 1000 } else { 8 }, || {
                Reader::default().append(black_box(&bytes)).unwrap()[0].blob.len()
            });
        }
    } else {
        for line in std::io::stdin().lines() {
            println!("{}", common::answer(&line.unwrap()));
        }
    }
}
