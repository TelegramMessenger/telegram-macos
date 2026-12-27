use std::fmt::Write;
use telegram_clipboard_format::{charset, contents, link_formats, offered, pasteboard_type, text};

fn hex(out: &mut String, bytes: &[u8]) {
    for byte in bytes {
        let _ = write!(out, "{byte:02x}");
    }
    out.push(' ');
}

fn some(out: &mut String, value: Option<String>) {
    match value {
        Some(value) => hex(out, value.as_bytes()),
        None => out.push_str("nil "),
    }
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
        let format = std::str::from_utf8(format).ok()?;
        let kind = std::str::from_utf8(part()?).ok()?;
        let data = part()?;
        let formats: Vec<&str> = std::str::from_utf8(part()?).ok()?.split('\0').collect();
        some(&mut out, pasteboard_type(format));
        some(&mut out, charset(format, data).map(|charset| format!("{charset:?}")));
        some(&mut out, text(data, format));
        out.push_str("offered ");
        offered(&formats, kind).iter().for_each(|format| hex(&mut out, format.as_bytes()));
        out.push_str("links ");
        link_formats(&formats).iter().for_each(|format| hex(&mut out, format.as_bytes()));
        out.push_str("contents ");
        for (format, bytes) in contents(Some(data), kind) {
            hex(&mut out, format.as_bytes());
            hex(&mut out, bytes);
        }
        out.push('\n');
    }
    Some(out)
}
