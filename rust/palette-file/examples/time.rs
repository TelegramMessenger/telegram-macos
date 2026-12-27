use std::hint::black_box;
use std::time::Instant;
use telegram_palette_file::read;

fn main() {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/ColorPalette/Sources/ColorPalette/Palettes");
    let mut usual = 0.0;
    for entry in std::fs::read_dir(folder).expect("palettes") {
        let data = std::fs::read(entry.expect("a file").path()).expect("read");
        let mut best = f64::MAX;
        for _ in 0..200 {
            let start = Instant::now();
            black_box(read(black_box(&data))).expect("a palette");
            best = best.min(start.elapsed().as_secs_f64() * 1e6);
        }
        usual += best;
    }
    println!("7 built-in palettes: {usual} us");
    let colors: Vec<String> = (0..40000).map(|at| format!("\"k{at}\":\"#aabbcc\"")).collect();
    let big = format!("{{\"name\":\"x\",\"colors\":{{{}}}}}", colors.join(","));
    let start = Instant::now();
    black_box(read(big.as_bytes())).expect("read");
    println!("{} bytes: {} ms", big.len(), start.elapsed().as_secs_f64() * 1e3);
    for size in [1 << 20, 2 << 20] {
        let parts = [
            ("unclosed text", "{\"name\":\""),
            ("unclosed list", "{\"accentList\":["),
            ("unclosed wallpaper", "{\"wallpaper\":\""),
        ];
        for (what, start) in parts {
            let text = format!("{start}{}", "a".repeat(size));
            let start = Instant::now();
            assert!(read(black_box(text.as_bytes())).is_err());
            println!("{what}, {size} letters: {:.3} ms", start.elapsed().as_secs_f64() * 1e3);
        }
    }
}
