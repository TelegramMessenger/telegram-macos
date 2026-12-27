use std::io::{BufRead, BufWriter, Write};
use std::time::Instant;

fn plain(hex: &str) -> String {
    let bytes: Vec<u8> =
        (0..hex.len() / 2).filter_map(|i| u8::from_str_radix(&hex[2 * i..2 * i + 2], 16).ok()).collect();
    String::from_utf8_lossy(&bytes).into_owned()
}

fn main() {
    let bench = std::env::args().any(|argument| argument == "bench");
    let mut out = BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines().map_while(Result::ok) {
        let fields: Vec<&str> = line.split('\t').collect();
        let format = plain(fields[0]);
        let values: Vec<String> =
            fields[1].split(',').filter(|field| !field.is_empty()).map(|field| plain(&field[1..])).collect();
        let arguments: Vec<&str> = values.iter().map(String::as_str).collect();
        let wanted = plain(fields[2]);
        if bench {
            let reps = (2_000_000 / (format.len() + 40)).max(1);
            let mut times: Vec<f64> = (0..15)
                .map(|_| {
                    let start = Instant::now();
                    for _ in 0..reps {
                        std::hint::black_box(telegram_localized_format::format(
                            std::hint::black_box(&format),
                            std::hint::black_box(&arguments),
                        ));
                    }
                    start.elapsed().as_secs_f64() * 1e6 / reps as f64
                })
                .collect();
            times.sort_by(f64::total_cmp);
            let _ = writeln!(out, "{:.3}", times[7]);
            continue;
        }
        let result = telegram_localized_format::format(&format, &arguments);
        let range = result
            .range_of(&arguments, &wanted)
            .map_or("-".to_owned(), |range| format!("{}+{}", range.start, range.len()));
        for byte in result.text.bytes() {
            let _ = write!(out, "{byte:02x}");
        }
        let _ = writeln!(out, "\t{range}");
    }
}
