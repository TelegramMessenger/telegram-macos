use std::hint::black_box;
use std::time::Instant;
use telegram_hls_playback::{Segment, part_timing, read_playlist};

fn list(count: usize) -> String {
    let mut text = "#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXT-X-VERSION:6\n#EXT-X-MEDIA-SEQUENCE:1\n#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"mtproto:1234567890123456789\",BYTERANGE=\"1420@0\"\n".to_owned();
    let mut start = 1552;
    for index in 0..count {
        let length = 300_000 + index * 7919 % 200_000;
        let duration = if index + 1 == count { "1.75" } else { "5" };
        text += &format!("#EXTINF:{duration}\n#EXT-X-BYTERANGE:{length}@{start}\nmtproto:1234567890123456789\n");
        start += length;
    }
    text + "\n#EXT-X-ENDLIST\n"
}

fn measure(name: &str, mut work: impl FnMut()) {
    let mut count = 1u32;
    loop {
        let start = Instant::now();
        (0..count).for_each(|_| work());
        if start.elapsed().as_millis() > 20 {
            break;
        }
        count *= 2;
    }
    let best = (0..15).map(|_| {
        let start = Instant::now();
        (0..count).for_each(|_| work());
        start.elapsed()
    });
    let best = best.min().unwrap_or_default();
    println!("{name}: {:.1} ns", best.as_secs_f64() * 1e9 / f64::from(count));
}

fn main() {
    for count in [6, 120, 1440, 20_000] {
        let text = list(count);
        let mut segments: Vec<Segment> = Vec::with_capacity(count);
        measure(&format!("playlist of {count} segments"), || {
            segments.clear();
            assert!(read_playlist(black_box(&text), |segment| segments.push(segment)).is_ok());
        });
    }
    for path in std::env::args().skip(1) {
        let Ok(part) = std::fs::read(&path) else { continue };
        measure(&path, || {
            black_box(part_timing(black_box(&part), part.len() as u64));
        });
    }
}
