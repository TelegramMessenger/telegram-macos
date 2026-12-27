use std::io::{self, BufRead, Write};
use telegram_news_reader_plan::{cache_stamp, eviction_indices, prepare};

fn main() -> io::Result<()> {
    let mut out = io::BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        let line = line?;
        let mut fields = line.split_whitespace();
        let tag = fields.next().unwrap();
        let a: usize = fields.next().unwrap().parse().unwrap();
        let b: usize = fields.next().unwrap().parse().unwrap();
        if tag == "p" {
            let flags: Vec<u8> = fields.next().unwrap_or("").bytes().map(|v| v - b'0').collect();
            let mut states = vec![0; flags.len()];
            assert!(prepare(&flags, a, b & 1 != 0, b & 2 != 0, b & 4 != 0, &mut states));
            for state in states {
                write!(out, "{state}")?;
            }
        } else {
            let entries: Vec<_> = fields.map(|v| {
                let stamp: u64 = v.parse().unwrap();
                cache_stamp(stamp >> 1, stamp & 1 != 0).unwrap()
            }).collect();
            let mut indices = vec![0; entries.len()];
            let count = eviction_indices(&entries, a, b, &mut indices).unwrap();
            for (i, index) in indices[..count].iter().enumerate() {
                if i != 0 { write!(out, ",")?; }
                write!(out, "{index}")?;
            }
        }
        writeln!(out)?;
    }
    Ok(())
}
