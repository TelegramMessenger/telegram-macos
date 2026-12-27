use std::hint::black_box;
use std::time::Instant;
use telegram_screen_updates::{ArchiveKind, Error, Index, Manifest, SourcesManifest, archive_names};

fn read(kind: &str, input: &[u8]) -> Result<usize, Error> {
    Ok(match kind {
        "index" => black_box(Index::parse(input, |_, _| true, Some("stable"))?).builds.len(),
        "manifest" => black_box(Manifest::parse(input)?).files.len(),
        "sources" => black_box(SourcesManifest::parse(input)?).files.len(),
        "names" => black_box(archive_names(input, ArchiveKind::Update)?).len(),
        _ => black_box(archive_names(input, ArchiveKind::Sources)?).len(),
    })
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [kind, small, large, rounds] = &arguments[..] else {
        return Err("speed index|manifest|sources|names|source-names <small file> <large file> <rounds>".into());
    };
    read(kind, &std::fs::read(small)?)?;
    let input = std::fs::read(large)?;
    let mut times = Vec::new();
    for _ in 0..rounds.parse()? {
        let start = Instant::now();
        read(kind, &input)?;
        times.push(start.elapsed().as_nanos());
    }
    times.sort();
    println!("{:.4}", times.get(times.len() / 2).map_or(0.0, |time| *time as f64 / 1e6));
    Ok(())
}
