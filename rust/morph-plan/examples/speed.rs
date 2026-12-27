use std::hint::black_box;
use std::time::Instant;
use telegram_morph_plan::{Plan, Rect, State};

fn main() {
    let from = State::from_rect(Rect { x: 40.0, y: 600.0, width: 44.0, height: 44.0 }, 22.0, 0.0);
    let to = State::from_rect(Rect { x: 40.0, y: 180.0, width: 360.0, height: 420.0 }, 16.0, 1.0);
    let time = |name: &str, calls: usize, work: &mut dyn FnMut(usize)| {
        let mut best = f64::MAX;
        for _ in 0..9 {
            let start = Instant::now();
            for call in 0..calls {
                work(call);
            }
            best = best.min(start.elapsed().as_secs_f64() * 1e9 / calls as f64);
        }
        println!("{name} | rust {best:.1} ns");
    };
    time("a plan, opening", 500, &mut |_| {
        black_box(Plan::new(black_box(from), black_box(to), State::default(), true));
    });
    let plan = Plan::new(from, to, State::default(), true);
    time("one state", 100_000, &mut |call| {
        black_box(plan.state(black_box((call % 100) as f64 / 250.0)));
    });
}
