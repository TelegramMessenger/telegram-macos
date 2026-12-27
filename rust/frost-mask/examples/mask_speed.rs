use std::time::Instant;
use telegram_frost_mask::mask;

fn main() {
    for (side, radius) in [(128, 6.0), (256, 3.0 * 256.0 / 121.0), (512, 6.0), (512, 12.0), (1024, 12.0)] {
        let half = side as i64 / 2;
        let alpha = |index: usize| {
            let (x, y) = ((index % side) as i64 - half, (index / side) as i64 - half);
            [0, 0, 0, ((half * half - x * x - y * y) / 8).clamp(0, 255) as u8]
        };
        let pixels: Vec<u8> = (0..side * side).flat_map(alpha).collect();
        let mut times = [(); 9].map(|_| {
            let start = Instant::now();
            std::hint::black_box(mask(&pixels, side, side, side * 4, radius));
            start.elapsed().as_secs_f64() * 1000.0
        });
        times.sort_by(f64::total_cmp);
        println!("{side} x {side}, radius {radius:.2}: least {:.3} ms, middle {:.3} ms", times[0], times[4]);
    }
}
