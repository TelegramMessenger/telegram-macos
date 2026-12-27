use std::time::Instant;
use telegram_emoji_glyphs::{key, panel};

fn main() {
    let path = std::env::args().nth(1).expect("EmojiOrderingTable.swift");
    let source = std::fs::read_to_string(path).expect("the table");
    let tables: Vec<Vec<&str>> = source
        .lines()
        .filter_map(|line| line.trim().strip_prefix('"')?.split_once('"'))
        .map(|(table, _)| table.split(' ').collect())
        .collect();
    let bundled: [Vec<&str>; 8] = std::array::from_fn(|at| tables[at].clone());
    let bikes: Vec<String> = (0x1f300..=0x1faff)
        .filter_map(char::from_u32)
        .map(|c| format!("{c}\u{200d}\u{2640}\u{fe0f}"))
        .collect();
    for (name, ordered, extra) in [
        ("small", 4, 10),
        ("bundled", usize::MAX, 600),
        ("large", usize::MAX, 2000),
    ] {
        let rows: [Vec<&str>; 8] =
            std::array::from_fn(|at| bundled[at].iter().take(ordered).copied().collect());
        let mut known: std::collections::HashSet<String> = std::collections::HashSet::new();
        let mut inventory: Vec<(String, &str)> = Vec::new();
        for &value in rows.iter().flatten() {
            if known.insert(key(value).into_owned()) {
                inventory.push((key(value).into_owned(), value));
            }
        }
        let count = inventory.len() + extra;
        for value in &bikes {
            if inventory.len() < count && known.insert(key(value).into_owned()) {
                inventory.push((key(value).into_owned(), value));
            }
        }
        let inventory: Vec<(&str, &str)> = inventory
            .iter()
            .map(|(key, value)| (key.as_str(), *value))
            .collect();
        let mut times = Vec::new();
        let mut size = 0;
        for _ in 0..15 {
            let start = Instant::now();
            let result = std::hint::black_box(panel(std::hint::black_box(&rows), &[], &inventory));
            times.push(start.elapsed().as_secs_f64() * 1e3);
            size = result.iter().map(Vec::len).sum::<usize>();
        }
        times.sort_by(f64::total_cmp);
        println!(
            "{name}: {} sequences, rows of {size}, rust {:.3} ms",
            inventory.len(),
            times[7]
        );
    }
}
