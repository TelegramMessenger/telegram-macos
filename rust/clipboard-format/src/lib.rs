#![forbid(unsafe_code)]

use telegram_characters::{canonical, cluster_end};

pub const STRING: &str = "public.utf8-plain-text";
pub const HTML: &str = "public.html";
pub const CONCEALED: &str = "org.nspasteboard.ConcealedType";

pub const LINK_FORMATS: [&str; 4] =
    ["text/uri-list", "text/uri-list;charset=utf-8", "x-special/gnome-copied-files", "text/x-moz-url"];

const PRIVATE_PREFIX: &str = "application/x-telegram-pasteboard.";

struct Entry {
    kind: &'static str,
    written: &'static [&'static str],
    also_read: &'static [&'static str],
}

const fn entry(kind: &'static str, written: &'static [&'static str], also_read: &'static [&'static str]) -> Entry {
    Entry { kind, written, also_read }
}

const PLAIN_ALSO: [&str; 5] = [
    "text/plain;charset=utf-16",
    "text/plain;charset=utf-16le",
    "text/plain;charset=utf-16be",
    "text/plain;charset=iso-8859-1",
    "STRING",
];

const HTML_ALSO: [&str; 5] = [
    "text/html;charset=utf-8",
    "text/html;charset=utf-16",
    "text/html;charset=utf-16le",
    "text/html;charset=utf-16be",
    "text/html;charset=iso-8859-1",
];

const ENTRIES: [Entry; 16] = [
    entry(STRING, &["text/plain;charset=utf-8", "UTF8_STRING", "text/plain"], &PLAIN_ALSO),
    entry(HTML, &["text/html"], &HTML_ALSO),
    entry("public.rtf", &["text/rtf", "application/rtf"], &[]),
    entry("public.png", &["image/png"], &[]),
    entry("public.tiff", &["image/tiff"], &[]),
    entry("com.adobe.pdf", &["application/pdf"], &[]),
    entry(CONCEALED, &["x-kde-passwordManagerHint"], &[]),
    entry("public.jpeg", &["image/jpeg"], &["image/jpg"]),
    entry("public.heic", &["image/heic"], &[]),
    entry("public.heif", &["image/heif"], &[]),
    entry("public.svg-image", &["image/svg+xml"], &["image/svg+xml;charset=utf-8"]),
    entry("org.webmproject.webp", &["image/webp"], &[]),
    entry("com.compuserve.gif", &["image/gif"], &[]),
    entry("com.microsoft.bmp", &["image/bmp"], &["image/x-bmp"]),
    entry("com.microsoft.ico", &["image/x-icon", "image/vnd.microsoft.icon"], &[]),
    entry("com.adobe.photoshop-image", &["image/vnd.adobe.photoshop"], &[]),
];

fn clusters(text: &str) -> impl Iterator<Item = &str> {
    let mut start = 0;
    std::iter::from_fn(move || {
        let end = if start < text.len() {
            cluster_end(text, start)
        } else {
            return None;
        };
        let cluster = &text[start..end];
        start = end;
        Some(cluster)
    })
}

fn has_prefix(text: &str, prefix: &str) -> bool {
    text.starts_with(prefix) && cluster_end(text, prefix.len() - 1) == prefix.len()
}

fn has_suffix(text: &str, suffix: &str) -> bool {
    text.strip_suffix(suffix).is_some_and(|rest| {
        let ends = clusters(text).scan(0, |end, cluster| {
            *end += cluster.len();
            Some(*end)
        });
        ends.take_while(|&end| end <= rest.len()).last().unwrap_or(0) == rest.len()
    })
}

fn split_semicolon(text: &str) -> Vec<&str> {
    let mut parts = Vec::new();
    let mut start = 0;
    let mut end = 0;
    for cluster in clusters(text) {
        let next = end + cluster.len();
        if cluster == ";" {
            if start < end {
                parts.push(&text[start..end]);
            }
            start = next;
        }
        end = next;
    }
    if start < end {
        parts.push(&text[start..end]);
    }
    parts
}

fn normalized(format: &str) -> String {
    let key = if format.is_ascii() {
        let mut key = String::with_capacity(format.len());
        for byte in format.bytes() {
            if byte != b'"' && !char::from(byte).is_whitespace() {
                key.push(char::from(byte.to_ascii_lowercase()));
            }
        }
        key
    } else {
        let lower: String = format.chars().flat_map(char::to_lowercase).collect();
        let kept = |cluster: &&str| *cluster != "\"" && !cluster.chars().next().is_some_and(char::is_whitespace);
        let filtered: String = clusters(&lower).filter(kept).collect();
        canonical(&filtered).into_owned()
    };
    if !has_prefix(&key, "text/") || !key.contains(';') {
        return key;
    }
    let parts = if key.is_ascii() {
        key.split(';').filter(|part| !part.is_empty()).collect()
    } else {
        split_semicolon(&key)
    };
    let Some(&base) = parts.first() else {
        return key;
    };
    if !matches!(base, "text/plain" | "text/html" | "text/uri-list") {
        return key;
    }
    let mut charset: Option<&str> = None;
    let mut count = 0usize;
    for &part in &parts[1..] {
        if part == "charset" || has_prefix(part, "charset=") {
            if charset.is_none() {
                charset = Some(part);
            }
            count += 1;
        }
    }
    match charset {
        None if base == "text/uri-list" => format!("{base};charset=utf-8"),
        None => base.into(),
        Some("charset=utf8") if count == 1 => format!("{base};charset=utf-8"),
        Some(value) if count == 1 && (parts.len() > 2 || value == "charset=utf-8") => format!("{base};{value}"),
        Some(_) => key,
    }
}

fn entry_of(kind: &str) -> Option<&'static Entry> {
    let kind = canonical(kind);
    ENTRIES.iter().find(|entry| entry.kind == kind)
}

fn decoded(text: &str) -> Option<String> {
    let mut bytes = text.bytes();
    let mut escaped = Vec::with_capacity(text.len());
    let digit = |byte: u8| char::from(byte).to_digit(16);
    while let Some(byte) = bytes.next() {
        escaped.push(match byte {
            b'%' => (digit(bytes.next()?)? << 4 | digit(bytes.next()?)?) as u8,
            byte => byte,
        });
    }
    let mut out = String::with_capacity(escaped.len());
    for chunk in escaped.utf8_chunks() {
        out.push_str(chunk.valid());
        match chunk.invalid() {
            [] => {}
            [0xa9] => out.push('\u{fffd}'),
            _ => return None,
        }
    }
    Some(out)
}

pub fn pasteboard_type(format: &str) -> Option<String> {
    if has_prefix(&canonical(format), PRIVATE_PREFIX) {
        if let Some(suffix) = format.strip_prefix(PRIVATE_PREFIX) {
            return decoded(suffix);
        }
        return decoded(&clusters(format).skip(PRIVATE_PREFIX.len()).collect::<String>());
    }
    let key = normalized(format);
    let has = |entry: &&Entry| entry.written.iter().chain(entry.also_read).any(|name| name.eq_ignore_ascii_case(&key));
    ENTRIES.iter().find(has).map(|entry| entry.kind.into())
}

fn private_format(kind: &str) -> String {
    let mut name = String::from(PRIVATE_PREFIX);
    for byte in kind.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._".contains(&byte) {
            name.push(char::from(byte));
        } else {
            const HEX: &[u8; 16] = b"0123456789ABCDEF";
            name.push('%');
            name.push(char::from(HEX[usize::from(byte >> 4)]));
            name.push(char::from(HEX[usize::from(byte & 15)]));
        }
    }
    name
}

pub fn offered<'a>(formats: &[&'a str], kind: &str) -> Vec<&'a str> {
    let keys: Vec<String> = formats.iter().map(|format| normalized(format)).collect();
    let find = |wanted: &str| keys.iter().position(|key| key.eq_ignore_ascii_case(wanted)).map(|place| formats[place]);
    match entry_of(kind) {
        Some(entry) => entry.written.iter().chain(entry.also_read).filter_map(|name| find(name)).collect(),
        None => find(&normalized(&private_format(kind))).into_iter().collect(),
    }
}

pub fn link_formats<'a>(formats: &[&'a str]) -> Vec<&'a str> {
    let keys: Vec<String> = formats.iter().map(|format| normalized(format)).collect();
    let find = |wanted: &&str| keys.iter().position(|key| key == wanted).map(|place| formats[place]);
    LINK_FORMATS.iter().filter_map(find).collect()
}

pub fn contents<'a>(data: Option<&'a [u8]>, kind: &str) -> Vec<(String, &'a [u8])> {
    let Some(data) = (if canonical(kind) == CONCEALED { Some(&b"secret"[..]) } else { data }) else {
        return Vec::new();
    };
    match entry_of(kind) {
        Some(entry) => entry.written.iter().map(|&name| (name.into(), data)).collect(),
        None => vec![(private_format(kind), data)],
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Charset {
    Utf16,
    Utf16LittleEndian,
    Utf16BigEndian,
    Latin1,
}

pub fn charset(format: &str, data: &[u8]) -> Option<Charset> {
    let key = normalized(format);
    if key == "string" {
        return Some(Charset::Latin1);
    }
    if has_prefix(&key, "text/plain;") || has_prefix(&key, "text/html;") {
        let named = [
            (";charset=utf-16", Charset::Utf16),
            (";charset=utf-16le", Charset::Utf16LittleEndian),
            (";charset=utf-16be", Charset::Utf16BigEndian),
            (";charset=iso-8859-1", Charset::Latin1),
        ];
        if let Some(&(_, charset)) = named.iter().find(|(end, _)| has_suffix(&key, end)) {
            return Some(charset);
        }
    }
    (data.starts_with(&[0xff, 0xfe]) || data.starts_with(&[0xfe, 0xff])).then_some(Charset::Utf16)
}

fn utf16(mut data: &[u8], charset: Charset) -> Option<String> {
    let mut is_big = charset == Charset::Utf16BigEndian;
    if charset == Charset::Utf16 {
        is_big = !data.starts_with(&[0xff, 0xfe]);
        if !is_big || data.starts_with(&[0xfe, 0xff]) {
            data = &data[2..];
        }
    }
    let (units, _) = data.as_chunks::<2>();
    let low = usize::from(is_big);
    if units.iter().all(|pair| pair[1 - low] == 0 && pair[low].is_ascii()) {
        return String::from_utf8(units.iter().map(|pair| pair[low]).collect()).ok();
    }
    let unit = |&pair: &[u8; 2]| {
        if is_big { u16::from_be_bytes(pair) } else { u16::from_le_bytes(pair) }
    };
    char::decode_utf16(units.iter().map(unit)).collect::<Result<_, _>>().ok()
}

pub fn text(data: &[u8], format: &str) -> Option<String> {
    match charset(format, data) {
        Some(Charset::Latin1) => {
            let end = data.iter().rposition(|&byte| byte != 0).map_or(0, |place| place + 1);
            let data = &data[..end];
            if data.is_ascii() {
                return String::from_utf8(data.to_vec()).ok();
            }
            Some(data.iter().map(|&byte| char::from(byte)).collect())
        }
        Some(charset) => {
            if !data.len().is_multiple_of(2) {
                return None;
            }
            let mut end = data.len();
            while end > 0 && data[end - 1] == 0 && data[end - 2] == 0 {
                end -= 2;
            }
            utf16(&data[..end], charset)
        }
        None => {
            let end = data.iter().rposition(|&byte| byte != 0).map_or(0, |place| place + 1);
            let data = &data[..end];
            let data = data.strip_prefix(b"\xef\xbb\xbf").unwrap_or(data);
            String::from_utf8(data.to_vec()).ok()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn built_in_formats_need_only_ascii_case_folding() {
        for entry in ENTRIES {
            for name in entry.written.iter().chain(entry.also_read) {
                assert_eq!(normalized(name), name.to_ascii_lowercase());
                assert_eq!(pasteboard_type(name).as_deref(), Some(entry.kind));
            }
        }
        let formats = ["STRING", "Text/Plain; mode=flowed; charset=\"UTF8\"", "text/plain"];
        assert_eq!(offered(&formats, STRING), [formats[1], formats[2], formats[0]]);
    }
}
