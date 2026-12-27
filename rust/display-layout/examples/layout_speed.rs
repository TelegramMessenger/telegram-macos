use std::hint::black_box;
use std::time::Instant;
use telegram_display_layout::{Layout, Monitor, Rect};

fn main() {
    for (count, repeats) in [(2, 20_000), (4, 10_000), (16, 1_000), (64, 100)] {
        let names: Vec<String> = (0..count).map(|at| format!("\\\\?\\DISPLAY#MON{at}#5&1")).collect();
        let monitors: Vec<Monitor> = (0..count)
            .map(|at| {
                let (left, top) = ((at % 8) as i32 * 1920, (at / 8) as i32 * 1080);
                Monitor {
                    identifier: &names[at],
                    bounds: Rect { left, top, right: left + 1920, bottom: top + 1080 },
                    work_area: Some(Rect { left, top, right: left + 1920, bottom: top + 1040 }),
                    scale: f64::from([96, 120, 144, 192][at % 4]) / 96.0,
                    refresh_rate: 60.0,
                    is_primary: at == 0,
                }
            })
            .collect();
        let mut best = f64::INFINITY;
        let mut sum = 0.0;
        for _ in 0..7 {
            let start = Instant::now();
            for _ in 0..repeats {
                let layout = Layout::new(black_box(&monitors)).expect("a layout");
                sum += layout.screens()[count - 1].frame.x;
            }
            best = best.min(start.elapsed().as_secs_f64() * 1e6 / f64::from(repeats));
        }
        println!("{count} displays: {best:.2} us ({sum})");
    }
}
