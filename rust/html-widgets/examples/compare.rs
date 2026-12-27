#![forbid(unsafe_code)]
#[path = "../tests/common/mod.rs"]
mod common;
fn main() {
    if let Some(size) = std::env::args().nth(1) {
        let size: usize = size.parse().unwrap();
        let text = "abc<&>\n".repeat(size);
        let count = 262144 / size;
        let start = std::time::Instant::now();
        let sum: usize =
            (0..count).map(|_| telegram_html_widgets::markup::escape(std::hint::black_box(&text)).len()).sum();
        println!("{sum} {}", start.elapsed().as_nanos() as f64 / count as f64);
    } else {
        for i in 0..200000 {
            println!("{}", common::answer(i))
        }
    }
}
