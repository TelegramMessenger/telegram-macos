use std::hint::black_box;
use std::time::Instant;
use telegram_video_thumbnail::{Color, Format, Frame, Shown, thumbnail};

fn status(key: &str) -> usize {
    let text = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = text.lines().find_map(|line| line.strip_prefix(key));
    line.and_then(|line| line.split_whitespace().next()?.parse().ok()).unwrap_or(0)
}

fn main() {
    let numbers: Vec<usize> = std::env::args().skip(1).map(|word| word.parse().expect("a number")).collect();
    let [format, width, height, turn, maximum_width, maximum_height, primaries, transfer] = numbers[..] else {
        panic!("format width height turn maximum-width maximum-height primaries transfer")
    };
    let format = [Format::Bgra, Format::VideoRange, Format::FullRange, Format::VideoRangeAlpha][format];
    let count = format.byte_count(width, height).expect("a size");
    let bytes: Vec<u8> = (0..count).map(|at| (at.wrapping_mul(2_654_435_761 >> 7) >> 3) as u8).collect();
    let color = Color { matrix: 2, primaries: primaries as i64, transfer: transfer as i64 };
    let frame = Frame::new(format, width, height, &bytes, color).expect("a frame");
    let matrix = [[1.0, 0.0, 0.0, 1.0], [0.0, 1.0, -1.0, 0.0], [1.0, 0.25, 0.0, 1.0]][turn];
    let shown = Shown { width, height, sample_aspect_ratio: 1.0, matrix: Some(matrix) };
    let _ = std::fs::write("/proc/self/clear_refs", "5");
    let base = status("VmRSS:");
    let (mut times, mut size) = (Vec::new(), (0, 0, 0u64));
    for _ in 0..7 {
        let start = Instant::now();
        let picture = thumbnail(black_box(&frame), &shown, maximum_width as f64, maximum_height as f64);
        times.push(start.elapsed().as_secs_f64() * 1e3);
        let picture = black_box(picture).expect("a thumbnail");
        size = (picture.width, picture.height, picture.bgra.iter().map(|&byte| u64::from(byte)).sum());
    }
    times.sort_by(f64::total_cmp);
    let peak = status("VmHWM:").saturating_sub(base);
    println!("{}x{} sum {} median {:.3} ms peak {peak} KiB", size.0, size.1, size.2, times[3]);
}
