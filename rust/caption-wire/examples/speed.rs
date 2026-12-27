use std::hint::black_box;
use std::time::Instant;
use telegram_caption_wire::{Event, Word, decode_events, encode_events};

fn main() {
    for (name, count) in [("5 words", 5_usize), ("100 words", 100), ("16,000 words", 16_000)] {
        let words: Vec<Word> = (0..count)
            .map(|place| Word { text: format!("word{place}").into(), start: 1.0, end: 2.0, join: false })
            .collect();
        let events = vec![Event::Commit(words)];
        let calls = 200_000 / count;
        let mut best = [f64::MAX; 2];
        for _ in 0..9 {
            let start = Instant::now();
            for _ in 0..calls {
                black_box(encode_events(black_box(&events)));
            }
            best[0] = best[0].min(start.elapsed().as_secs_f64() * 1e6 / calls as f64);
            let bytes = encode_events(&events).expect("events");
            let start = Instant::now();
            for _ in 0..calls {
                black_box(decode_events(black_box(&bytes)));
            }
            best[1] = best[1].min(start.elapsed().as_secs_f64() * 1e6 / calls as f64);
        }
        println!("{name} | rust write {:.2} us | rust read {:.2} us", best[0], best[1]);
    }
}
