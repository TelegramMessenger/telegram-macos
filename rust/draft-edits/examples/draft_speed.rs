#![forbid(unsafe_code)]

use std::fmt::Write;
use std::hint::black_box;
use std::time::Instant;
use telegram_draft_edits::{Kind, Mark, Shortcuts, expand_shortcuts, fence_blocks};

fn main() {
    let args: Vec<_> = std::env::args().collect();
    let count = args[1].parse::<usize>().unwrap();
    let lines = args[2].parse::<usize>().unwrap();
    let send = args[3] == "s";
    let table = if send { std::fs::read_to_string(&args[4]).unwrap() } else { String::new() };
    let shortcuts: Shortcuts = table.lines().map(|line| line.split_once('\t').unwrap()).collect();
    let mut text = String::new();
    let mut expected = String::new();
    let mut marks = Vec::new();
    let mut labels = Vec::new();
    for i in 1..=lines {
        let start = text.len() as isize - if send { 0 } else { i as isize - 1 };
        let label = if send { format!("Item {i}") } else { format!("Example {i}") };
        let bold = Mark { kind: Kind::Bold, start, end: start + label.len() as isize, payload: 0 };
        marks.push(bold);
        let offset = (i as isize - 1) * if send { -4 } else { 12 };
        labels.push(Mark { start: start + offset, end: bold.end + offset, ..bold });
        if send {
            let tail = "The group agreed to meet at the station on Saturday.";
            writeln!(text, "{label} :grin: {tail}").unwrap();
            writeln!(expected, "{label} 😁 {tail}").unwrap();
        } else {
            let lead = format!("{label} · Select the rows above the threshold and inspect the result.");
            let code = format!("let result = items.filter {{ $0.count > {i} }}\nprint(result)");
            writeln!(text, "{lead}\n{code}").unwrap();
            writeln!(expected, "{lead}\n```swift\n{code}```").unwrap();
            let end = text.len() as isize - i as isize - 1;
            marks.push(Mark { kind: Kind::Pre, start: end - code.len() as isize, end, payload: 0 });
        }
    }
    let run = || {
        if send {
            expand_shortcuts(black_box(&text), &marks, 0..0, &shortcuts)
        } else {
            fence_blocks(black_box(&text), &marks, &["swift"])
        }
    };
    let mut result = run();
    let now = Instant::now();
    for _ in 0..count {
        result = black_box(run());
    }
    let elapsed = now.elapsed().as_nanos();
    let end = expected.encode_utf16().count();
    assert_eq!(result.text, expected);
    assert_eq!(result.marks, labels);
    assert_eq!(result.selection, if send { 0..end } else { end..end });
    eprintln!("{}", elapsed as f64 / count as f64);
}
