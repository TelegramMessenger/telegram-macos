use std::borrow::Cow;
use std::collections::HashSet;
use telegram_characters::cluster_end;
use telegram_export_text::is_windows_device_name;

pub const MAX_FILES: usize = 4096;
pub const MAX_PAYLOAD_BYTES: usize = 64 << 20;

fn prefix(s: &str, p: &str) -> bool {
    s.starts_with(p) && cluster_end(s, p.len() - 1) == p.len()
}

pub fn valid_path(path: &str) -> bool {
    if path.encode_utf16().count() >= 32768 || path.bytes().any(|b| b < 32 || b == b'/') {
        return false;
    }
    if prefix(path, "\\\\") {
        return path[2..].split_once('\\').is_some_and(|(host, rest)| {
            !matches!(host, "" | "." | "?") && !rest.is_empty() && !rest.starts_with('\\')
        });
    }
    matches!(path.as_bytes(), [drive, b':', b'\\', ..] if drive.is_ascii_alphabetic())
}

pub fn normalize_path(raw: &str, trim: bool) -> Option<Cow<'_, str>> {
    if raw.is_empty() || raw.encode_utf16().count() >= 32768 {
        return None;
    }
    let mut path = if prefix(raw, "\\\\?\\") {
        let rest = &raw[4..];
        if rest.len() > 4 && rest.as_bytes()[..4].eq_ignore_ascii_case(b"unc\\") && cluster_end(rest, 3) == 4 {
            Cow::Owned(format!("\\\\{}", &rest[4..]))
        } else {
            Cow::Borrowed(rest)
        }
    } else {
        Cow::Borrowed(raw)
    };
    if trim && path.ends_with('\\') && path.chars().nth(3).is_some() {
        let mut start = 0;
        for _ in 0..3 {
            start = cluster_end(&path, start);
        }
        if start < path.len() && !path[..path.len() - 1].ends_with(telegram_characters::joins_the_next) {
            path.to_mut().pop();
        }
    }
    valid_path(&path).then_some(path)
}

fn item(name: &str) -> bool {
    !name.is_empty()
        && !name.ends_with(['.', ' '])
        && !name.bytes().any(|b| b"<>:\"|?*".contains(&b))
        && !is_windows_device_name(name)
}

pub fn is_local_item(path: &str) -> bool {
    if prefix(path, "\\") {
        return false;
    }
    let rest = path.char_indices().nth(3).map_or("", |(i, _)| &path[i..]);
    rest.is_empty() || rest.split('\\').all(item)
}

pub fn is_share_item(path: &str) -> bool {
    if !prefix(path, "\\\\") {
        return false;
    }
    let mut parts = path[2..].split('\\');
    let Some(server) = parts.next() else { return false };
    let Some(share) = parts.next() else { return false };
    item(server)
        && item(share)
        && !share.eq_ignore_ascii_case("pipe")
        && !share.eq_ignore_ascii_case("mailslot")
        && parts.clone().next().is_some()
        && parts.all(item)
}

fn allowed(path: &str) -> bool {
    path.len() > 3 && !path.as_bytes().contains(&127) && (is_local_item(path) || is_share_item(path))
}

fn key(path: &str) -> String {
    if path.is_ascii() { path.to_ascii_lowercase() } else { path.chars().flat_map(char::to_lowercase).collect() }
}

pub fn encode_files<'a>(paths: impl IntoIterator<Item = &'a str>) -> Option<Vec<u8>> {
    let mut seen = HashSet::new();
    let mut data = vec![0; 20];
    data[0] = 20;
    data[16] = 1;
    for path in paths {
        if !valid_path(path) || !allowed(path) || !seen.insert(key(path)) {
            continue;
        }
        for u in path.encode_utf16().chain([0]) {
            data.extend_from_slice(&u.to_le_bytes());
        }
        if seen.len() == MAX_FILES {
            break;
        }
    }
    if seen.is_empty() {
        return None;
    }
    data.extend_from_slice(&[0, 0]);
    Some(data)
}

pub fn decode_files(data: &[u8]) -> Vec<String> {
    let mut paths = Vec::new();
    if !(20..=MAX_PAYLOAD_BYTES).contains(&data.len()) {
        return paths;
    }
    let offset = u32::from_le_bytes(data[..4].try_into().unwrap()) as usize;
    if !(20..=data.len()).contains(&offset) {
        return paths;
    }
    let mut seen = HashSet::new();
    let mut rest = &data[offset..];
    let wide = data[16..20] != [0; 4];
    while paths.len() < MAX_FILES {
        let raw = if wide {
            let mut units = rest.as_chunks::<2>().0.iter().copied().map(u16::from_le_bytes);
            let Some(n) = units.position(|u| u == 0) else { break };
            if n == 0 {
                break;
            }
            let part = &rest[..n * 2];
            rest = &rest[n * 2 + 2..];
            if n >= 32768 {
                continue;
            }
            Cow::Owned(
                char::decode_utf16(part.as_chunks::<2>().0.iter().copied().map(u16::from_le_bytes))
                    .map(|c| c.unwrap_or(char::REPLACEMENT_CHARACTER))
                    .collect::<String>(),
            )
        } else {
            let Some(n) = rest.iter().position(|&b| b == 0) else { break };
            if n == 0 {
                break;
            }
            let part = &rest[..n];
            rest = &rest[n + 1..];
            let Some(path) = super::utf8(part) else { continue };
            Cow::Borrowed(path)
        };
        if let Some(path) = normalize_path(&raw, false)
            && allowed(&path)
            && seen.insert(key(&path))
        {
            paths.push(path.into_owned());
        }
    }
    paths
}
