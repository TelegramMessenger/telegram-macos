#![forbid(unsafe_code)]

#[path = "../tests/common/mod.rs"]
mod common;

use std::hint::black_box;
use std::time::Instant;
use telegram_draft_blocks::{Block, Format, Mark, Style, convert};

fn main() {
    let args: Vec<_> = std::env::args().collect();
    let n: usize = args[1][1..].parse().unwrap();
    let count: usize = args[2].parse().unwrap();
    let mut text = String::new();
    let mut marks = Vec::new();
    let mut payloads = Vec::new();
    for i in 1..=n {
        let a = text.len() as isize;
        let label = format!("Item {i}");
        let b = a + label.len() as isize;
        text.push_str(&label);
        text.push_str(" A summary of the discussion and our next steps for May.");
        if args[1].starts_with('q') && i % 4 == 0 {
            marks.push(Mark { range: a..text.len() as isize, format: Format::Quote });
            payloads.push("0".to_owned());
        }
        marks.push(Mark { range: a..b, format: Format::Style(Style::Bold) });
        payloads.push(String::new());
        marks.push(Mark { range: b + 1..b + 10, format: Format::Link { equality_key: i } });
        payloads.push(format!("https://example.org/{i}"));
        if i != n {
            text.push('\n');
        }
    }
    if n == 0 {
        text = std::fs::read_to_string("guidelines.md").unwrap();
    }
    let text: Vec<_> = text.encode_utf16().collect();
    let draft = convert(&text, &marks);
    if count == 0 {
        println!("{}", common::describe(&draft, &text, &payloads));
        return;
    }
    let top = draft.blocks.len()
        - draft
            .blocks
            .iter()
            .map(|b| match b {
                Block::Quote { children, .. } => children.len(),
                _ => 0,
            })
            .sum::<usize>();
    if n > 0 {
        assert_eq!(n, top);
    }
    let expected = draft.blocks.len();
    drop(draft);
    let start = Instant::now();
    let mut total = 0;
    for _ in 0..count {
        total += black_box(convert(black_box(&text), black_box(&marks))).blocks.len();
    }
    assert_eq!(total, expected * count);
    println!("{} {}", top, start.elapsed().as_secs_f64() * 1e6 / count as f64);
}
