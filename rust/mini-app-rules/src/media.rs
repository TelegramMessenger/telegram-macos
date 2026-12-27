use crate::text::{contains, ends_with, has_control, lowercased, starts_with};
use crate::url::parse_or_encoded;

pub fn is_allowed(address: &str) -> bool {
    if address.is_empty() || address.contains('\\') || has_control(address) {
        return false;
    }
    let Some(url) = parse_or_encoded(address) else {
        return false;
    };
    let secure = url.scheme.as_deref().is_some_and(|scheme| lowercased(scheme) == "https");
    if !secure || url.user || url.password {
        return false;
    }
    url.host.is_some_and(|host| is_public_host(&lowercased(&host)))
}

fn is_public_host(host: &str) -> bool {
    let mut host = host;
    if starts_with(host, "[") && ends_with(host, "]") {
        host = host.get(1..host.len() - 1).unwrap_or("");
    }
    if ends_with(host, ".") {
        host = host.get(..host.len() - 1).unwrap_or("");
    }
    if host.is_empty() {
        return false;
    }
    if let Some(address) = parse_canonical_ipv4(host) {
        return is_public_ipv4(address);
    }
    if contains(host, ':') {
        return parse_ipv6(host).is_some_and(is_public_ipv6);
    }
    let labels: Vec<&[u8]> = host.split('.').map(str::as_bytes).collect();
    let valid = |label: &&[u8]| {
        (1..=63).contains(&label.len())
            && label.first() != Some(&b'-')
            && label.last() != Some(&b'-')
            && label.iter().all(|&byte| byte.is_ascii_digit() || byte.is_ascii_lowercase() || byte == b'-')
    };
    if labels.len() < 2 || !labels.iter().all(valid) {
        return false;
    }
    let top = labels.last().is_some_and(|top| top.len() >= 2 && top.iter().any(u8::is_ascii_lowercase));
    top && host != "localhost" && !host.ends_with(".localhost") && !host.ends_with(".local")
}

pub fn parse_canonical_ipv4(host: &str) -> Option<[u8; 4]> {
    let mut parts = host.split('.');
    let mut address = [0; 4];
    for byte in &mut address {
        let part = parts.next()?;
        let plain = (1..=3).contains(&part.len())
            && !(part.len() > 1 && part.starts_with('0'))
            && part.bytes().all(|digit| digit.is_ascii_digit());
        *byte = part.parse().ok().filter(|_| plain)?;
    }
    parts.next().is_none().then_some(address)
}

fn hex_group(group: &str) -> Option<u16> {
    let plain = (1..=4).contains(&group.len()) && group.bytes().all(|byte| byte.is_ascii_hexdigit());
    u16::from_str_radix(group, 16).ok().filter(|_| plain)
}

fn groups(part: &str) -> Vec<&str> {
    if part.is_empty() { Vec::new() } else { part.split(':').collect() }
}

pub fn parse_ipv6(host: &str) -> Option<[u8; 16]> {
    if host.is_empty() || host.len() > 64 || contains(host, '%') {
        return None;
    }
    let (head, tail, compressed) = match host.split_once("::") {
        Some((_, tail)) if tail.contains("::") => return None,
        Some((head, tail)) => (head, tail, true),
        None => (host, "", false),
    };
    let mut head = groups(head);
    let mut tail = groups(tail);
    let mut embedded = None;
    if let Some(&last) = tail.last().filter(|last| last.contains('.')) {
        embedded = Some(parse_canonical_ipv4(last)?);
        tail.pop();
    } else if !compressed && let Some(&last) = head.last().filter(|last| last.contains('.')) {
        embedded = Some(parse_canonical_ipv4(last)?);
        head.pop();
    }
    let mut words = head.into_iter().map(hex_group).collect::<Option<Vec<u16>>>()?;
    let mut rest = tail.into_iter().map(hex_group).collect::<Option<Vec<u16>>>()?;
    if let Some([a, b, c, d]) = embedded {
        rest.extend([u16::from_be_bytes([a, b]), u16::from_be_bytes([c, d])]);
    }
    let total = words.len() + rest.len();
    if compressed {
        if total >= 8 {
            return None;
        }
        words.resize(8 - rest.len(), 0);
    } else if total != 8 {
        return None;
    }
    words.extend(rest);
    let mut bytes = [0; 16];
    for (pair, word) in bytes.as_chunks_mut::<2>().0.iter_mut().zip(words) {
        *pair = word.to_be_bytes();
    }
    Some(bytes)
}

pub fn is_public_ipv4([a, b, _, _]: [u8; 4]) -> bool {
    !(a == 0
        || a == 10
        || a == 127
        || a >= 224
        || (a == 169 && b == 254)
        || (a == 172 && b & 0xf0 == 16)
        || (a == 192 && b == 168)
        || (a == 100 && b & 0xc0 == 64))
}

pub fn is_public_ipv6(bytes: [u8; 16]) -> bool {
    let value = u128::from_be_bytes(bytes);
    let [first, second, ..] = bytes;
    if value <= 1 || first == 0xff || (first == 0xfe && second & 0xc0 == 0x80) || first & 0xfe == 0xfc {
        return false;
    }
    let prefix = value >> 32;
    if [0, 0xffff, 0xffff_0000, 0x0064_ff9b_u128 << 64].contains(&prefix) {
        let [.., a, b, c, d] = bytes;
        return is_public_ipv4([a, b, c, d]);
    }
    true
}
