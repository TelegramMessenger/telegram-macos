use std::hint::black_box;
use std::time::Instant;
use telegram_preview_ranges::PreviewEdits;

fn main() {
    for (name, words) in [("10 words, 3 cuts", 10usize), ("200 words, 40 cuts", 200), ("2000 words, 400 cuts", 2000)] {
        let text = "word😀 ".repeat(words);
        let cuts: Vec<_> = (0..words / 5 + 1).map(|place| (place as i64 * 35)..(place as i64 * 35 + 4)).collect();
        let calls = 200_000 / words;
        let mut best = f64::MAX;
        for _ in 0..9 {
            let start = Instant::now();
            for _ in 0..calls {
                let mut result = black_box(&text).clone();
                let edits = PreviewEdits::remove(black_box(&cuts), &mut result).expect("edits");
                let length = 7 * words as i64;
                black_box(edits.remap(3..length - 3));
                black_box(edits.remaining(3..length - 3));
            }
            best = best.min(start.elapsed().as_secs_f64() * 1e9 / calls as f64);
        }
        println!("{name} | rust {best:.0} ns");
    }
}
