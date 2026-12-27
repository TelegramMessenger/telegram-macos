use std::hint::black_box;
use std::ops::Range;
use std::time::Instant;
use telegram_rich_text_copy::{Style, copy};

fn selection(n: isize, long: &str) -> (String, Vec<(Range<isize>, Style<'_>)>) {
    use Style::*;
    let mut marks = Vec::new();
    if n == 20000 {
        marks.push((0..2 * n, Link(long)));
        for i in 0..n {
            marks.push((i..2 * n - i, [Bold, Italic, Underline, Strikethrough, Code][i as usize % 5]));
            marks.push((2 * i..2 * i + 1, Quote));
        }
        return ("a\n".repeat(n as usize), marks);
    }
    let line = "Travel details & times <update> • Билеты на поезд уже куплены 🚆. Meet at the main entrance.\n";
    for i in 0..n {
        let j = i * line.encode_utf16().count() as isize;
        marks.push((j..j + 14, Bold));
        marks.push((j + 23..j + 31, Link("https://example.org/rail?t=1&n=2")));
        marks.push((j + 34..j + 53, Italic));
    }
    (line.repeat(n as usize), marks)
}

fn main() {
    let mut args = std::env::args().skip(1);
    let lines = args.next().unwrap().parse().unwrap();
    let count: usize = args.next().unwrap().parse().unwrap();
    let long = format!("https://a/{}", "&".repeat(4096));
    let (text, marks) = selection(lines, &long);
    let run = || black_box(copy(black_box(&text), black_box(&marks)));
    let size = {
        let result = run();
        if count == 0 {
            println!("{} {}", result.html.len(), result.rtf.len());
            print!("{}{}", result.html, result.rtf);
            return;
        }
        result.html.len() + result.rtf.len()
    };
    let start = Instant::now();
    for _ in 0..count {
        let result = run();
        assert_eq!(result.html.len() + result.rtf.len(), size);
    }
    println!("{size} {}", start.elapsed().as_secs_f64() * 1000.0 / count as f64);
}
