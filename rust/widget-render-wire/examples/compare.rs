#[path = "../tests/common/mod.rs"]
mod common;
use std::hint::black_box;
use std::io::{self, BufRead};
use std::time::Instant;
use telegram_widget_render_wire::Request;

fn main() {
    if std::env::args().nth(1).as_deref() == Some("speed") {
        for (size, repeats) in [(4096, 10000), (4 << 20, 30)] {
            let payload = vec![65; size];
            let mut times = Vec::new();
            for _ in 0..7 {
                let start = Instant::now();
                for _ in 0..repeats {
                    let request = Request::Decode { payload: black_box(&payload), gzip_only: false };
                    let (op, body) = request.encode().unwrap();
                    black_box(Request::decode(op, black_box(&body)).unwrap());
                }
                times.push(start.elapsed().as_secs_f64() * 1e6 / f64::from(repeats));
            }
            times.sort_by(f64::total_cmp);
            println!("{size} {}", times[3]);
        }
        return;
    }
    for line in io::stdin().lock().lines().map_while(Result::ok) {
        println!("{}", common::answer(&line).as_deref().unwrap_or("-"));
    }
}
