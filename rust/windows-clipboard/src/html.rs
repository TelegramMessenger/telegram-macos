use super::MAX_TEXT_BYTES;
use std::io::Write;
use telegram_characters::cluster_end;

const START: &[u8] = b"<!--StartFragment-->";
const END: &[u8] = b"<!--EndFragment-->";
const PREFIX: &[u8] = b"<html><body>\r\n";
const SUFFIX: &[u8] = b"\r\n</body></html>";

pub fn encode_html(html: &str) -> Vec<u8> {
    let first = 105 + PREFIX.len() + START.len();
    let fragment = if html.as_bytes().contains(&0) {
        std::borrow::Cow::Owned(html.bytes().filter(|&b| b != 0).collect::<Vec<_>>())
    } else {
        std::borrow::Cow::Borrowed(html.as_bytes())
    };
    let last = first + fragment.len();
    let end = last + END.len() + SUFFIX.len();
    let mut out = Vec::with_capacity(end);
    write!(
        out,
        "Version:0.9\r\nStartHTML:0000000105\r\nEndHTML:{end:010}\r\n\
                 StartFragment:{first:010}\r\nEndFragment:{last:010}\r\n"
    )
    .unwrap();
    out.extend_from_slice(PREFIX);
    out.extend_from_slice(START);
    out.extend_from_slice(&fragment);
    out.extend_from_slice(END);
    out.extend_from_slice(SUFFIX);
    out
}

fn trim(mut bytes: &[u8]) -> &[u8] {
    while let Some(rest) = bytes.strip_suffix(&[0]) {
        bytes = rest;
    }
    bytes
}

fn fragment(bytes: &[u8]) -> Option<&[u8]> {
    let first = bytes.windows(START.len()).position(|w| w == START)? + START.len();
    let rest = &bytes[first..];
    let last = rest.windows(END.len()).position(|w| w == END)?;
    Some(&rest[..last])
}

fn space(c: char) -> bool {
    matches!(c, '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}')
}

pub fn decode_html(bytes: &[u8]) -> Option<&str> {
    if bytes.is_empty() || bytes.len() > MAX_TEXT_BYTES {
        return None;
    }
    let header = &bytes[..bytes.len().min(4096)];
    let probe = String::from_utf8_lossy(header);
    if !header.get(..8).is_some_and(|s| s.eq_ignore_ascii_case(b"version:")) || cluster_end(&probe, 7) != 8 {
        let html = trim(bytes);
        return if html.is_empty() { None } else { super::utf8(html) };
    }
    let mut fields = [None; 4];
    for line in header.split(|b| matches!(b, 10 | 13)) {
        if line.first() == Some(&b'<') {
            break;
        }
        let Some(line) = super::utf8(line) else { continue };
        let Some((key, value)) = line.split_once(':') else { continue };
        let Some(i) = ["StartHTML", "EndHTML", "StartFragment", "EndFragment"]
            .iter()
            .position(|name| key.trim_matches(space).eq_ignore_ascii_case(name))
        else {
            continue;
        };
        if let Ok(n) = value.trim_matches(space).parse::<i64>()
            && n >= 0
        {
            fields[i] = usize::try_from(n).ok();
        }
    }
    let range = |i: usize| bytes.get(fields[i]?..fields[i + 1]?).map(trim);
    let html = if let Some(part) = range(2) {
        part
    } else {
        let full = range(0)?;
        fragment(full).unwrap_or(full)
    };
    super::utf8(html)
}
