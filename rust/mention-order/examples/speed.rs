use std::hint::black_box;
use std::time::Instant;
use telegram_mention_order::{Labels, Member, Name, ordered};

fn main() {
    let labels = Labels { hidden: "Hidden", deleted: "Deleted" };
    let authors: Vec<_> = (0..100).map(|i| i * 7 % 16).collect();
    for count in [64, 200, 2000] {
        let names: Vec<_> = (0..count).map(|i| format!("Person{}", i * 137 % count)).collect();
        let members: Vec<_> = names
            .iter()
            .enumerate()
            .map(|(i, name)| Member {
                id: i as i64,
                name: Name::User { first: Some(name), last: Some("Smith"), phone: None, anonymous: false },
            })
            .collect();
        let runs = 20000 / count;
        let mut times = Vec::new();
        let mut checksum = 0;
        for _ in 0..7 {
            let start = Instant::now();
            for _ in 0..runs {
                let order = ordered(black_box(&members), &authors, None, labels).unwrap();
                checksum += black_box(&order)[count / 2];
            }
            times.push(start.elapsed().as_nanos() / runs as u128);
        }
        times.sort_unstable();
        println!("Rust {count} {times:?} ns {checksum}");
    }
}
