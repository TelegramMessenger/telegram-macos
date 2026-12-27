#[path = "../tests/answers/mod.rs"]
mod answers;
#[allow(dead_code)]
#[path = "../tests/corpus/mod.rs"]
mod corpus;

use std::hint::black_box;
use std::time::Instant;

use telegram_markdown_article::{Message, article};

fn written(message: &[u8]) -> Vec<u8> {
    let message = Message::read(message);
    let written = message.and_then(|message| Some(article(&message, |link| Some(link.into()))?.write(&message)));
    written.unwrap_or_default()
}

fn time(message: &[u8]) -> f64 {
    let mut times = Vec::new();
    let start = Instant::now();
    while times.len() < 15 || start.elapsed().as_millis() < 300 {
        let start = Instant::now();
        drop(black_box(written(black_box(message))));
        times.push(start.elapsed().as_nanos());
    }
    times.sort_unstable();
    times[times.len() / 2] as f64 / 1000.0
}

fn put(output: &mut Vec<u8>, kind: u8, bytes: &[u8]) {
    output.push(kind);
    output.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
    output.extend_from_slice(bytes);
}

fn main() {
    let arguments: Vec<_> = std::env::args().skip(1).collect();
    let arguments: Vec<_> = arguments.iter().map(String::as_str).collect();
    let [mode, input, result] = arguments[..] else { panic!("mode, input and result") };
    let mut output = Vec::new();
    if mode == "cases" {
        let (seed, share) = input.split_once(',').unwrap();
        for case in corpus::cases(seed.parse().unwrap(), share.parse().unwrap()) {
            put(&mut output, case.has_filter.into(), &case.message);
        }
        std::fs::write(result, output).unwrap();
        return;
    }
    let input = std::fs::read(input).unwrap();
    let mut rest = &input[..];
    while let [kind, a, b, c, d, more @ ..] = rest {
        let (message, more) = more.split_at(u32::from_le_bytes([*a, *b, *c, *d]) as usize);
        rest = more;
        match mode {
            "answers" => put(&mut output, *kind, &answers::answer(message, *kind == 1)),
            "articles" => put(&mut output, *kind, &written(message)),
            _ => output.extend_from_slice(format!("{}\n", time(message)).as_bytes()),
        }
    }
    std::fs::write(result, output).unwrap();
}
