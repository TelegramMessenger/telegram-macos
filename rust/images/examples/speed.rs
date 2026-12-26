use std::env;
use std::fs;
use std::time::Instant;
use telegram_images::bitstream::holds_one_picture;
use telegram_images::icns;
use telegram_images::pdf_scan::PdfStreamScan;

fn memory(key: &str) -> usize {
    fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|text| {
            text.lines()
                .find(|line| line.starts_with(key))
                .and_then(|line| line.split_whitespace().nth(1).map(str::to_owned))
        })
        .and_then(|value| value.parse().ok())
        .unwrap_or(0)
}

fn inputs(path: &str) -> Vec<Vec<u8>> {
    let Ok(meta) = fs::metadata(path) else { return Vec::new() };
    if meta.is_dir() {
        let mut names: Vec<_> = fs::read_dir(path).unwrap().map(|entry| entry.unwrap().path()).collect();
        names.sort();
        names.iter().filter_map(|name| fs::read(name).ok()).collect()
    } else {
        vec![fs::read(path).unwrap()]
    }
}

fn main() {
    let arguments: Vec<String> = env::args().collect();
    let mode = arguments[2].as_str();
    let mut files = inputs(&arguments[3]);
    let repeats: usize = arguments.get(4).map_or(1, |value| value.parse().unwrap());
    let splits: Vec<(Vec<u8>, Vec<u8>)> = if mode == "bit" {
        files
            .iter()
            .map(|file| {
                let split = usize::from(file[0]) << 8 | usize::from(file[1]);
                (file[2..2 + split].to_vec(), file[2 + split..].to_vec())
            })
            .collect()
    } else {
        Vec::new()
    };
    let _ = fs::write("/proc/self/clear_refs", "5");
    let before = memory("VmRSS:");
    let mut checksum = 0usize;
    let start = Instant::now();
    for _ in 0..repeats {
        for (index, file) in files.iter_mut().enumerate() {
            checksum = checksum.wrapping_add(match mode {
                "scan" => PdfStreamScan::parse(file).map_or(1, |scan| {
                    scan.hide(file);
                    scan.structures.len() + file.len()
                }),
                "icns" => icns::representation(file, 64).map_or(1, |range| range.len()),
                "bit" => {
                    let (configuration, data) = &splits[index];
                    if holds_one_picture(false, configuration, data) { 1 } else { 2 }
                }
                _ => 0,
            });
        }
    }
    let elapsed = start.elapsed().as_secs_f64() * 1000.0 / repeats as f64;
    println!(
        "ms {elapsed} rss_before_kb {before} peak_kb {} inputs {} check {checksum}",
        memory("VmHWM:"),
        files.len()
    );
}
