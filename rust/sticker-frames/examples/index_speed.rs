use std::hint::black_box;
use std::time::Instant;
use telegram_sticker_frames::{Entry, Index};

fn main() {
    for count in [30, 60, 180] {
        let entry = |frame| Entry { offset: frame * 7000, length: 3000 + frame * 7919 % 9000, finished: true };
        let frames = (0..count).map(|frame| (frame, entry(frame))).collect();
        let index = Index { fps: 60, start_frame: 0, end_frame: 180, frames };
        let (mut write, mut read) = (f64::INFINITY, f64::INFINITY);
        for _ in 0..500 {
            let start = Instant::now();
            let stored = black_box(&index).encode();
            write = write.min(start.elapsed().as_nanos() as f64 / 1000.0);
            let start = Instant::now();
            let restored = Index::decode(black_box(&stored), 1 << 20);
            read = read.min(start.elapsed().as_nanos() as f64 / 1000.0);
            assert_eq!(restored.as_ref(), Some(&index));
        }
        println!("{count} frames: write {write:.1} us, read {read:.1} us");
    }
}
