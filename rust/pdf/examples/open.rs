use std::{env, fs, time::Instant};
use telegram_pdf::File;

fn main() {
    let data = fs::read(env::args_os().nth(1).expect("PDF path")).expect("read PDF");
    let start = Instant::now();
    let file = File::open(&data).expect("benchmark file");
    println!("{} {} {}", file.pages.len(), file.budget.left(), start.elapsed().as_nanos());
}
