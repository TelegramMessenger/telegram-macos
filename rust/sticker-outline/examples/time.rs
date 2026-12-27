use std::hint::black_box;
use std::time::Instant;
use telegram_sticker_outline::trace;

fn main() {
    for (name, side) in [("disc", 64), ("disc", 256), ("checkers", 256), ("comb", 256)] {
        let rgba: Vec<u8> = (0..side * side)
            .flat_map(|at| {
                let (x, y) = (at % side, at / side);
                let middle = side as isize / 2;
                let (dx, dy) = (x as isize - middle, y as isize - middle);
                let solid = match name {
                    "disc" => dx * dx + dy * dy < middle * middle * 8 / 10,
                    "checkers" => (x + y) % 2 == 0,
                    _ => y == 0 || x % 2 == 0,
                };
                [0, 0, 0, if solid { 255 } else { 0 }]
            })
            .collect();
        let mut best = f64::MAX;
        for _ in 0..50 {
            let start = Instant::now();
            black_box(trace(black_box(&rgba), side));
            best = best.min(start.elapsed().as_secs_f64() * 1e3);
        }
        println!("{name} {side}: {best:.3} ms");
    }
}
