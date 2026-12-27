use std::hint::black_box;
use std::io::{BufRead, Write};
use std::time::Instant;
use telegram_rich_rows::{column_widths, hugging_buttons, justified_buttons, spacing};

#[path = "../tests/text/mod.rs"]
mod text;
use text::Case;

fn run(case: &Case) {
    match case {
        Case::Table { cells, columns, empty, available, border } => {
            black_box(column_widths(cells, *columns, *empty, *available, *border));
        }
        &Case::Justified { count, available, inset, rtl } => {
            black_box(justified_buttons(count, available, inset, rtl));
        }
        Case::Hugging { widths, alignment, available, inset, rtl } => {
            black_box(hugging_buttons(widths, *alignment, *available, *inset, *rtl));
        }
        &Case::Spacing { upper, lower } => {
            black_box(spacing(upper, lower));
        }
    }
}

fn main() {
    let rounds: usize = std::env::args().nth(1).map_or(0, |n| n.parse().unwrap());
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        let case = text::case(&line.unwrap());
        if rounds == 0 {
            writeln!(out, "{}", text::answer(&case)).unwrap();
            continue;
        }
        let mut times = Vec::new();
        for _ in 0..15 {
            let start = Instant::now();
            for _ in 0..rounds {
                run(black_box(&case));
            }
            times.push(start.elapsed().as_secs_f64() * 1e6 / rounds as f64);
        }
        times.sort_by(f64::total_cmp);
        writeln!(out, "{:.3}", times[7]).unwrap();
    }
}
