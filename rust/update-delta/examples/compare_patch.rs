use std::io::{self, BufRead, Write};
use std::time::Instant;
use update_delta::{BinaryPatch, DeltaArchive, DeltaLimits};

fn digest(bytes: &[u8]) -> u64 {
    let mut value = 0xcbf2_9ce4_8422_2325_u64;
    let (words, rest) = bytes.as_chunks::<8>();
    for word in words {
        value = (value ^ u64::from_le_bytes(*word)).wrapping_mul(0x100_0000_01b3);
        value ^= value >> 29;
    }
    for &byte in rest {
        value = (value ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3);
    }
    value
}

fn answer(old: &[u8], patch: &[u8], output: &mut Vec<u8>) -> bool {
    output.clear();
    BinaryPatch::new(patch, 1 << 27).is_ok_and(|patch| patch.apply(old, output).is_ok())
}

fn member(packed: &[u8], size: &str, output: &mut Vec<u8>) -> bool {
    output.clear();
    let hash = "0".repeat(40);
    let zeros = "0".repeat(64);
    let length = packed.len();
    let table = format!(
        "<xar><subdoc subdoc_name='binary-delta-attributes'><major-version>2</major-version><before-tree-sha1>{hash}</before-tree-sha1><after-tree-sha1>{hash}</after-tree-sha1></subdoc><toc><file><name>a</name><type>file</type><data><length>{length}</length><offset>0</offset><size>{size}</size><encoding style='application/x-bzip2'/><extracted-checksum style='sha256'>{zeros}</extracted-checksum></data></file></toc></xar>"
    );
    let mut bytes = b"xar!\x00\x1c\x00\x01".to_vec();
    bytes.extend(1_u64.to_be_bytes());
    bytes.extend((table.len() as u64).to_be_bytes());
    bytes.extend([0; 5]);
    bytes.extend(packed);
    let Ok(archive) = DeltaArchive::open(&bytes, DeltaLimits::default(), |_, _, sink| {
        sink.write_all(table.as_bytes()).is_ok()
    }) else {
        return false;
    };
    let mut scratch = Vec::new();
    let found = archive.entries().next().and_then(|entry| {
        let done = entry.contents(&mut scratch, |_, _, _| false, |_, _| [0; 32]);
        done.ok().map(|contents| output.extend_from_slice(contents))
    });
    found.is_some()
}

fn main() -> io::Result<()> {
    let times: usize = std::env::args()
        .nth(1)
        .and_then(|word| word.parse().ok())
        .unwrap_or(0);
    let mut out = io::stdout().lock();
    let mut output = Vec::new();
    for line in io::stdin().lock().lines() {
        let line = line?;
        let (first, second) = line.split_once(' ').ok_or(io::ErrorKind::InvalidInput)?;
        let size = first.strip_prefix("member:");
        let old = if size.is_some() {
            Vec::new()
        } else {
            std::fs::read(first)?
        };
        let patch = std::fs::read(second)?;
        let run = |output: &mut Vec<u8>| match size {
            Some(size) => member(&patch, size, output),
            None => answer(&old, &patch, output),
        };
        if times == 0 {
            let done = run(&mut output);
            writeln!(out, "{done} {} {:x}", output.len(), digest(&output))?;
            continue;
        }
        let mut taken: Vec<f64> = (0..times)
            .map(|_| {
                let start = Instant::now();
                std::hint::black_box(run(&mut output));
                start.elapsed().as_secs_f64() * 1e3
            })
            .collect();
        taken.sort_by(f64::total_cmp);
        writeln!(out, "{:.1}", taken[times / 2])?;
    }
    Ok(())
}
