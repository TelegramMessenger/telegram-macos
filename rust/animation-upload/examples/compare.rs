#[path = "../tests/common/mod.rs"]
mod common;
use std::time::Instant;
use telegram_animation_upload::*;

struct History<'a>(&'a [File<'a>]);

impl Channel for History<'_> {
    fn scan(&mut self, from: i32) -> Option<Window> {
        let mut window = Window::default();
        for id in from + 1..=(from + 100).min(self.0.len() as i32) {
            window.message_ids.push(id);
            window.documents.push(Document {
                source: id as usize - 1,
                message_id: id,
                file_name: None,
                caption: String::new(),
                size: 64,
            });
        }
        Some(window)
    }
    fn download(&mut self, d: &Document) -> Option<&[u8]> {
        Some(self.0[d.source].bytes)
    }
    fn send(&mut self, _: &str, _: &[u8]) -> SendResult {
        panic!()
    }
    fn sleep(&mut self, _: f64) {}
    fn log(&mut self, _: Event<'_>) {}
}

fn main() {
    let logs = std::env::args().any(|arg| arg == "--logs");
    let unicode = std::env::args().any(|arg| arg == "--unicode");
    if let Some(size) = std::env::args().nth(1).filter(|_| !logs && !unicode) {
        let n = size.parse::<usize>().unwrap();
        let data: Vec<_> = (0..n).map(|i| (i.to_string(), format!("{i:064}"))).collect();
        let start = Instant::now();
        let mut total = 0;
        for _ in 0..4000 / n {
            let files: Vec<_> = data.iter().map(|(name, bytes)| File { name, bytes: bytes.as_bytes() }).collect();
            total += Plan::new(&files, Timing::default()).unwrap().run(&mut History(&files)).unwrap().posted.len();
        }
        println!("{} {total}", start.elapsed().as_nanos() as f64 / (4000 / n) as f64);
    } else {
        for seed in 0..200000 {
            if unicode {
                println!("{}", common::owned_answer_mode(seed, logs, true));
                continue;
            }
            let expected = if logs { common::answer_with_logs(seed, true) } else { common::answer(seed) };
            assert_eq!(common::owned_answer(seed, logs), expected, "owned replay seed {seed}");
            println!("{expected}")
        }
    }
}
