#[path = "../tests/support/mod.rs"]
mod support;

use std::io::{BufWriter, Write, stdout};

fn main() -> std::io::Result<()> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [kind, first, last] = arguments.as_slice() else {
        eprintln!("usage: write_inputs parts|playlists|answers-parts|answers-playlists FIRST LAST");
        return Ok(());
    };
    let seeds = first.parse().unwrap_or(0)..last.parse().unwrap_or(0);
    let mut out = BufWriter::new(stdout().lock());
    for seed in seeds {
        let bytes = match kind.as_str() {
            "parts" => support::part(seed),
            "playlists" => support::playlist(seed).into_bytes(),
            "answers-parts" => {
                writeln!(out, "{}", support::part_answer(&support::part(seed)))?;
                continue;
            }
            _ => {
                writeln!(out, "{}", support::playlist_answer(&support::playlist(seed)))?;
                continue;
            }
        };
        out.write_all(&(bytes.len() as u32).to_le_bytes())?;
        out.write_all(&bytes)?;
    }
    out.flush()
}
