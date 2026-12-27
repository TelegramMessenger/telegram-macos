#![forbid(unsafe_code)]
#[path = "../tests/common/mod.rs"]
mod common;
use telegram_video_message::{Event, Machine};
fn main() {
    if let Some(size) = std::env::args().nth(1) {
        let size: usize = size.parse().unwrap();
        let count = 262144 / size;
        let start = std::time::Instant::now();
        let mut sum = 0;
        for _ in 0..count {
            let mut m = Machine::new("a");
            for e in [Event::Start, Event::Ready, Event::Prepared] {
                sum += m.handle(e).len()
            }
            for j in 0..size {
                sum += m.handle(Event::Elapsed((j % 60) as f64)).len()
            }
            sum += m.handle(Event::Stop).len() + m.handle(Event::Ended(2.)).len()
        }
        println!("{sum} {}", start.elapsed().as_nanos() as f64 / count as f64);
    } else {
        for i in 0..200000 {
            println!("{}", common::answer(i))
        }
    }
}
