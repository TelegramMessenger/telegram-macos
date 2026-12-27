use std::fmt::Write;
use std::hint::black_box;
use std::time::{Duration, Instant};
use telegram_clipboard_links::{contents, links};

fn hex(out: &mut String, bytes: &[u8]) {
    for byte in bytes {
        let _ = write!(out, "{byte:02x}");
    }
    out.push(' ');
}

#[allow(dead_code)]
pub fn timed(bytes: &[u8], times: u32) -> Option<(usize, Duration)> {
    let mut rest = bytes;
    let mut part = || -> Option<&[u8]> {
        let (length, tail) = rest.split_at_checked(4)?;
        let (part, tail) = tail.split_at_checked(u32::from_le_bytes(length.try_into().ok()?) as usize)?;
        rest = tail;
        Some(part)
    };
    let (format, data) = (std::str::from_utf8(part()?).ok()?, part()?);
    let (mut total, start) = (0, Instant::now());
    for _ in 0..times {
        let found = links(black_box(data), black_box(format));
        total += contents(&found).iter().map(|(_, bytes)| bytes.len()).sum::<usize>();
    }
    Some((total / times as usize, start.elapsed()))
}

pub fn answers(bytes: &[u8]) -> Option<String> {
    let (mut rest, mut out) = (bytes, String::new());
    let mut part = || -> Option<&[u8]> {
        let (length, tail) = rest.split_at_checked(4)?;
        let (part, tail) = tail.split_at_checked(u32::from_le_bytes(length.try_into().ok()?) as usize)?;
        rest = tail;
        Some(part)
    };
    while let Some(format) = part() {
        let found = links(part()?, std::str::from_utf8(format).ok()?);
        out.push_str("files ");
        found.files.iter().for_each(|file| hex(&mut out, file.as_bytes()));
        out.push_str("web ");
        found.web.iter().for_each(|url| hex(&mut out, url.as_bytes()));
        out.push_str("contents ");
        for (format, bytes) in contents(&found) {
            hex(&mut out, format.as_bytes());
            hex(&mut out, &bytes);
        }
        out.push('\n');
    }
    Some(out)
}
