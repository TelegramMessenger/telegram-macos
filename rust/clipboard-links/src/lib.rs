#![forbid(unsafe_code)]

use std::borrow::Cow;
use telegram_characters::{canonical, cluster_end, extends_the_last};
use telegram_host_names::to_ascii;

const MOZILLA: &str = "text/x-moz-url";

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Links {
    pub files: Vec<String>,
    pub web: Vec<String>,
}

fn clusters(text: &str) -> impl Iterator<Item = &str> {
    let mut start = 0;
    std::iter::from_fn(move || {
        let end = if start < text.len() { cluster_end(text, start) } else { return None };
        let cluster = &text[start..end];
        start = end;
        Some(cluster)
    })
}

fn is_mozilla(format: &str) -> bool {
    if format.is_ascii() {
        return format
            .bytes()
            .filter(|&byte| byte != b'"' && !char::from(byte).is_whitespace())
            .map(|byte| byte.to_ascii_lowercase())
            .eq(MOZILLA.bytes());
    }
    let lower: String = format.chars().flat_map(char::to_lowercase).collect();
    let kept = |cluster: &&str| *cluster != "\"" && !cluster.chars().next().is_some_and(char::is_whitespace);
    canonical(&clusters(&lower).filter(kept).collect::<String>()) == MOZILLA
}

fn is_unreserved(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || b"-._~".contains(&byte)
}

fn is_plain(byte: u8) -> bool {
    is_unreserved(byte) || b"!$&'()*+,;=".contains(&byte)
}

fn is_escape(bytes: &[u8], place: usize) -> bool {
    matches!(bytes.get(place..place + 3), Some([b'%', high, low]) if high.is_ascii_hexdigit() && low.is_ascii_hexdigit())
}

fn escape(out: &mut String, byte: u8) {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    out.push('%');
    out.push(char::from(HEX[usize::from(byte >> 4)]));
    out.push(char::from(HEX[usize::from(byte & 15)]));
}

fn append(out: &mut String, part: &str, also: &[u8]) {
    let bytes = part.as_bytes();
    for (place, &byte) in bytes.iter().enumerate() {
        if is_plain(byte) || also.contains(&byte) || is_escape(bytes, place) {
            out.push(char::from(byte));
        } else {
            escape(out, byte);
        }
    }
}

fn decodes_to_utf8(host: &str) -> bool {
    if !host.contains('%') {
        return true;
    }
    let digit = |byte: u8| char::from(byte).to_digit(16);
    let mut bytes = host.bytes();
    let mut decoded = Vec::with_capacity(host.len());
    while let Some(byte) = bytes.next() {
        decoded.push(match byte {
            b'%' => match (bytes.next().and_then(digit), bytes.next().and_then(digit)) {
                (Some(high), Some(low)) => (high << 4 | low) as u8,
                _ => return false,
            },
            byte => byte,
        });
    }
    std::str::from_utf8(&decoded).is_ok()
}

fn append_host(out: &mut String, host: &str) -> Option<bool> {
    if !host.is_ascii() {
        let bytes = host.as_bytes();
        let is_allowed = |&byte: &u8| !byte.is_ascii() || is_plain(byte);
        if !bytes.iter().all(is_allowed) {
            return None;
        }
        let ascii = to_ascii(host)?;
        out.push_str(&ascii);
        return Some(true);
    }
    let bytes = host.as_bytes();
    let is_valid = (0..bytes.len()).all(|place| {
        is_plain(bytes[place])
            || is_escape(bytes, place)
            || (place > 0 && is_escape(bytes, place - 1))
            || (place > 1 && is_escape(bytes, place - 2))
    });
    out.push_str(host);
    is_valid.then(|| !host.is_empty() && decodes_to_utf8(host))
}

pub fn web_url(text: &str) -> Option<String> {
    let (scheme, rest) = text.split_once(':')?;
    if !scheme.eq_ignore_ascii_case("http") && !scheme.eq_ignore_ascii_case("https") {
        return None;
    }
    let rest = rest.strip_prefix("//")?;
    let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    let (authority, rest) = rest.split_at(end);
    let mut out = format!("{scheme}://");
    let (userinfo, server) = match authority.rsplit_once('@') {
        Some((userinfo, server)) => (Some(userinfo), server),
        None => (None, authority),
    };
    if let Some(userinfo) = userinfo {
        match userinfo.split_once(':') {
            Some((user, password)) => {
                append(&mut out, user, b"");
                out.push(':');
                append(&mut out, password, b":");
            }
            None => append(&mut out, userinfo, b""),
        }
        out.push('@');
    }
    let port = if let Some(open) = server.strip_prefix('[') {
        let (address, after) = open.split_once(']')?;
        let (address, zone) = address.split_once('%').map_or((address, None), |(address, zone)| (address, Some(zone)));
        if (address.is_empty() && zone.is_none()) || !address.bytes().all(|byte| is_plain(byte) || byte == b':') {
            return None;
        }
        out.push('[');
        out.push_str(address);
        if let Some(zone) = zone {
            let written = format!("%{zone}");
            let bytes = written.as_bytes();
            let is_written = (0..bytes.len()).all(|place| {
                is_unreserved(bytes[place])
                    || is_escape(bytes, place)
                    || (place > 0 && is_escape(bytes, place - 1))
                    || (place > 1 && is_escape(bytes, place - 2))
            });
            if is_written && zone.starts_with("25") {
                if !decodes_to_utf8(zone) {
                    return None;
                }
                out.push_str(&written);
            } else {
                out.push_str("%25");
                for byte in zone.bytes() {
                    if is_unreserved(byte) {
                        out.push(char::from(byte));
                    } else {
                        escape(&mut out, byte);
                    }
                }
            }
        }
        out.push(']');
        match after.strip_prefix(':') {
            Some(port) => Some(port),
            None if after.is_empty() => None,
            None => return None,
        }
    } else {
        let (host, port) = server.split_once(':').map_or((server, None), |(host, port)| (host, Some(port)));
        if !append_host(&mut out, host)? {
            return None;
        }
        port
    };
    if let Some(port) = port {
        if !port.bytes().all(|byte| byte.is_ascii_digit()) {
            return None;
        }
        out.push(':');
        out.push_str(port);
    }
    let (rest, fragment) = rest.split_once('#').map_or((rest, None), |(rest, fragment)| (rest, Some(fragment)));
    let (path, query) = rest.split_once('?').map_or((rest, None), |(path, query)| (path, Some(query)));
    append(&mut out, path, b":@/");
    if let Some(query) = query {
        out.push('?');
        append(&mut out, query, b":@/?");
    }
    if let Some(fragment) = fragment {
        out.push('#');
        append(&mut out, fragment, b":@/?");
    }
    Some(out)
}

fn file_path_url(path: &str, is_directory: bool) -> String {
    let path = match path.trim_end_matches('/') {
        "" if !is_directory => "/",
        trimmed if !is_directory => trimmed,
        _ => path,
    };
    let mut url = String::from("file://");
    for byte in path.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~!$&'()*+,;=:@/".contains(&byte) {
            url.push(char::from(byte));
        } else {
            escape(&mut url, byte);
        }
    }
    if is_directory && !url.ends_with('/') {
        url.push('/');
    }
    url
}

fn percent_decoded(text: &str) -> Option<Cow<'_, str>> {
    if !text.contains('%') {
        return Some(Cow::Borrowed(text));
    }
    let mut bytes = text.bytes();
    let mut decoded = Vec::with_capacity(text.len());
    let digit = |byte: u8| char::from(byte).to_digit(16);
    while let Some(byte) = bytes.next() {
        decoded.push(match byte {
            b'%' => (digit(bytes.next()?)? << 4 | digit(bytes.next()?)?) as u8,
            byte => byte,
        });
    }
    let mut out = String::with_capacity(decoded.len());
    for chunk in decoded.utf8_chunks() {
        out.push_str(chunk.valid());
        match chunk.invalid() {
            [] => {}
            [0xa9] => out.push('\u{fffd}'),
            _ => return None,
        }
    }
    Some(Cow::Owned(out))
}

fn has(text: &str, part: &str) -> bool {
    let mut matches = text.match_indices(part);
    matches.any(|(place, _)| !text[place + part.len()..].starts_with(extends_the_last))
}

fn after<'a>(text: &'a str, prefix: &str, count: usize) -> Option<&'a str> {
    if text.is_ascii() {
        let (head, rest) = text.split_at_checked(count)?;
        return head.eq_ignore_ascii_case(prefix).then_some(rest);
    }
    let mut end = 0;
    for _ in 0..count {
        end += clusters(&text[end..]).next()?.len();
    }
    (canonical(&text[..end].to_lowercase()) == prefix).then(|| &text[end..])
}

pub fn file_url(uri: &str, is_directory: bool) -> Option<String> {
    Some(file_path_url(&file_path(uri)?, is_directory))
}

fn file_path(uri: &str) -> Option<Cow<'_, str>> {
    after(uri, "file:/", 6)?;
    let lower = uri.to_lowercase();
    if has(&lower, "%2f") || has(uri, "?") || has(uri, "#") {
        return None;
    }
    let location = after(uri, "file:", 5)?;
    let rest = after(location, "//", 2).unwrap_or(location);
    let mut slash = 0;
    let slash = clusters(rest).find_map(|cluster| {
        let place = slash;
        slash += cluster.len();
        (cluster == "/").then_some(place)
    })?;
    if !matches!(canonical(&rest[..slash].to_lowercase()).as_ref(), "" | "localhost") {
        return None;
    }
    percent_decoded(&rest[slash..]).filter(|path| !has(path, "\0"))
}

fn mozilla_text(data: &[u8]) -> Option<String> {
    let (pairs, rest) = data.as_chunks::<2>();
    if !rest.is_empty() {
        return None;
    }
    let units = pairs.iter().map(|&pair| u16::from_le_bytes(pair));
    char::decode_utf16(units).collect::<Result<_, _>>().ok()
}

fn is_blank(letter: char) -> bool {
    matches!(
        letter,
        '\0' | '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

pub enum Link<'a> {
    File(&'a str, bool),
    Web { original: &'a str, url: String },
}

pub fn read(data: &[u8], mozilla: bool, mut visit: impl FnMut(Link<'_>)) {
    fn web(original: &str, visit: &mut impl FnMut(Link<'_>)) {
        if let Some(url) = web_url(original) {
            visit(Link::Web { original, url });
        }
    }
    if mozilla {
        if let Some(text) = mozilla_text(data) {
            let text = text.trim_start_matches('\u{feff}');
            let list = text.split_once('\0').map_or(text, |(list, _)| list);
            for uri in list.lines().step_by(2) {
                web(uri, &mut visit);
            }
        }
        return;
    }
    for line in data.split(|&byte| byte == b'\n' || byte == b'\r').filter(|line| !line.is_empty()) {
        let line = line.strip_prefix(b"\xef\xbb\xbf").unwrap_or(line);
        let Ok(line) = std::str::from_utf8(line) else { continue };
        let uri = line.trim_matches(is_blank);
        let directory = uri.ends_with('/') && (uri.is_ascii() || clusters(uri).last() == Some("/"));
        if let Some(path) = file_path(uri) {
            visit(Link::File(&path, directory));
        } else {
            web(uri, &mut visit);
        }
    }
}

pub fn links(data: &[u8], format: &str) -> Links {
    let mut found = Links::default();
    read(data, is_mozilla(format), |link| match link {
        Link::File(path, directory) => found.files.push(file_path_url(path, directory)),
        Link::Web { url, .. } => found.web.push(url),
    });
    found
}

pub fn contents(links: &Links) -> Vec<(&'static str, Vec<u8>)> {
    let mut list = String::new();
    for uri in links.files.iter().chain(&links.web) {
        list.push_str(uri);
        list.push_str("\r\n");
    }
    if list.is_empty() {
        return Vec::new();
    }
    let mut result = vec![("text/uri-list", list.into_bytes())];
    if !links.files.is_empty() {
        let mut files = String::with_capacity(4 + links.files.iter().map(|uri| uri.len() + 1).sum::<usize>());
        files.push_str("copy");
        for uri in &links.files {
            files.push('\n');
            files.push_str(uri);
        }
        result.push(("x-special/gnome-copied-files", files.into_bytes()));
    }
    if let Some(url) = links.web.first() {
        let mut line = Vec::with_capacity((url.len() + 1) * 2);
        for unit in url.encode_utf16() {
            line.extend_from_slice(&unit.to_le_bytes());
        }
        line.extend_from_slice(b"\n\0");
        result.push((MOZILLA, line));
    }
    result
}
