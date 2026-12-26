use std::fmt::Write as _;
use telegram_images::bitstream::holds_one_picture;
use telegram_images::icns;
use telegram_images::pdf_scan::{self, Filter, PdfStreamScan};

pub fn fnv(bytes: &[u8]) -> String {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for &byte in bytes {
        hash = (hash ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{hash:x}")
}

pub fn decode(text: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(text.len() / 2);
    let mut rest = text.as_bytes();
    while !rest.is_empty() {
        if rest[0] == b'z' {
            let end = rest.iter().position(|&byte| byte == b'.').unwrap();
            let count: usize = std::str::from_utf8(&rest[1..end]).unwrap().parse().unwrap();
            out.resize(out.len() + count, 0);
            rest = &rest[end + 1..];
        } else {
            out.push(u8::from_str_radix(std::str::from_utf8(&rest[..2]).unwrap(), 16).unwrap());
            rest = &rest[2..];
        }
    }
    out
}

fn span(range: &std::ops::Range<usize>) -> String {
    format!("{}..{}", range.start, range.end)
}

fn icns_line(data: &[u8], pixels: usize) -> String {
    let mut out = String::new();
    let whole = icns::reads_elements(data, |kind, payload| {
        let name: String = String::from_utf8_lossy(&kind)
            .chars()
            .map(|letter| if letter < ' ' || letter == '\x7f' { '?' } else { letter })
            .collect();
        let _ = write!(out, "{name}:{} ", span(&payload));
        true
    });
    let stop = icns::reads_elements(data, |kind, _| &kind != b"ic09");
    let best = icns::representation(data, pixels)
        .map_or_else(|| "-".to_string(), |range| format!("{}:{}", range.len(), fnv(&data[range])));
    format!("{} {} {best} {out}", u8::from(whole), u8::from(stop))
}

fn scan_line(data: &[u8]) -> String {
    let hides = u8::from(pdf_scan::hides_filter(data));
    let Some(scan) = PdfStreamScan::parse(data) else { return format!("!{hides}") };
    let mut hidden = data.to_vec();
    scan.hide(&mut hidden);
    let mut out = format!("{hides} {}:{}", hidden.len(), fnv(&hidden));
    for &structure in &scan.structures {
        let filter = match structure.filter {
            Filter::None => "n",
            Filter::Flate => "f",
            Filter::Other => "o",
        };
        let length = structure.length.map_or_else(|| "-".to_string(), |length| length.to_string());
        let _ = write!(out, " {}:{filter}:{length}:{}", structure.start, pdf_scan::encoded_bytes(structure, data));
    }
    out.push_str(" |");
    let step = (data.len() / 61).max(1);
    let mut from = 0;
    while from < data.len() {
        let to = data.len().min(from + step);
        if scan.hides(from..to) {
            let _ = write!(out, "{from} ");
        }
        from += step;
    }
    out
}

pub fn answer(line: &str) -> String {
    let parts: Vec<&str> = line.split(' ').collect();
    match parts[0] {
        "icns" => icns_line(&decode(parts[2]), parts[1].parse().unwrap()),
        "scan" => scan_line(&decode(parts[1])),
        "bit" => u8::from(holds_one_picture(parts[1] == "a", &decode(parts[2]), &decode(parts[3]))).to_string(),
        other => panic!("mode {other}"),
    }
}
