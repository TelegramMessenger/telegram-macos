use crate::idna;

pub struct Url {
    pub scheme: Option<String>,
    pub host: Option<String>,
    pub port: Option<i64>,
    pub user: bool,
    pub password: bool,
    pub fragment: bool,
    pub absolute: String,
}

struct Authority {
    host: Option<String>,
    port: Option<i64>,
    user: bool,
    password: bool,
    text: String,
}

fn is_plain(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || b"-._~!$&'()*+,;=".contains(&byte)
}

fn escape_at(bytes: &[u8], at: usize) -> Option<u8> {
    let pair = bytes.get(at..at + 3).filter(|pair| pair.starts_with(b"%"))?;
    let digit = |byte: u8| char::from(byte).to_digit(16);
    let value = digit(*pair.get(1)?)? * 16 + digit(*pair.get(2)?)?;
    u8::try_from(value).ok()
}

fn is_valid(text: &str, extra: &[u8]) -> bool {
    let bytes = text.as_bytes();
    let mut at = 0;
    while let Some(&byte) = bytes.get(at) {
        if escape_at(bytes, at).is_some() {
            at += 3;
        } else if is_plain(byte) || extra.contains(&byte) {
            at += 1;
        } else {
            return false;
        }
    }
    true
}

fn encode_all(text: &str, extra: &[u8], out: &mut String) {
    for &byte in text.as_bytes() {
        if is_plain(byte) || extra.contains(&byte) {
            out.push(char::from(byte));
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
}

fn component(text: &str, extra: &[u8], out: &mut String) {
    let mut start = 0;
    let mut at = 0;
    while at < text.len() {
        if escape_at(text.as_bytes(), at).is_some() {
            encode_all(&text[start..at], extra, out);
            out.push_str(&text[at..at + 3]);
            at += 3;
            start = at;
        } else {
            at += 1;
        }
    }
    encode_all(&text[start..], extra, out);
}

fn decoded(text: &str) -> Option<String> {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut at = 0;
    while let Some(&byte) = bytes.get(at) {
        match escape_at(bytes, at).filter(|&value| value != 0) {
            Some(value) => {
                out.push(value);
                at += 3;
            }
            None => {
                out.push(byte);
                at += 1;
            }
        }
    }
    String::from_utf8(out).ok()
}

pub fn query_encoded(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    encode_all(text, b":@/?", &mut out);
    out
}

fn port_number(text: &str) -> Option<Option<i64>> {
    text.bytes().all(|byte| byte.is_ascii_digit()).then(|| text.parse().ok())
}

fn literal(inside: &str) -> Option<(String, String)> {
    let (address, zone) = match inside.split_once('%') {
        Some((address, zone)) => (address, Some(zone)),
        None => (inside, None),
    };
    if !address.bytes().all(|byte| is_plain(byte) || byte == b':') {
        return None;
    }
    let mut host = address.to_owned();
    let mut text = address.to_owned();
    if let Some(zone) = zone {
        host.push('%');
        text.push_str("%25");
        match zone.strip_prefix("25").filter(|rest| is_valid(rest, b"")) {
            Some(rest) => {
                host.push_str(&decoded(rest)?);
                text.push_str(rest);
            }
            None => {
                host.push_str(zone);
                component(zone, b"", &mut text);
            }
        }
    }
    Some((host, format!("[{text}]")))
}

fn registered_name(name: &str) -> Option<(Option<String>, String)> {
    if name.is_ascii() {
        return is_valid(name, b"").then(|| (decoded(name), name.to_owned()));
    }
    let ascii = idna::to_ascii(name)?;
    Some((Some(ascii.clone()), ascii))
}

fn authority(text: &str) -> Option<Authority> {
    let (userinfo, rest) = match text.rsplit_once('@') {
        Some((userinfo, rest)) => (Some(userinfo), rest),
        None => (None, text),
    };
    let mut out = String::new();
    let mut password = false;
    if let Some(userinfo) = userinfo {
        let (user, secret) = match userinfo.split_once(':') {
            Some((user, secret)) => (user, Some(secret)),
            None => (userinfo, None),
        };
        component(user, b"", &mut out);
        if let Some(secret) = secret {
            password = true;
            out.push(':');
            component(secret, b":", &mut out);
        }
        out.push('@');
    }
    let (host, written, port) = if let Some(open) = rest.strip_prefix('[') {
        let (inside, after) = open.split_once(']')?;
        let port = match after.strip_prefix(':') {
            Some(port) => Some(port),
            None if after.is_empty() => None,
            None => return None,
        };
        let (host, written) = literal(inside)?;
        (Some(host), written, port)
    } else {
        let (name, port) = match rest.split_once(':') {
            Some((name, port)) => (name, Some(port)),
            None => (rest, None),
        };
        let (host, written) = registered_name(name)?;
        (host, written, port)
    };
    out.push_str(&written);
    let number = match port {
        Some(port) => {
            out.push(':');
            out.push_str(port);
            port_number(port)?
        }
        None => None,
    };
    Some(Authority { host, port: number, user: userinfo.is_some(), password, text: out })
}

fn is_scheme(text: &str) -> bool {
    text.is_empty()
        || text.starts_with(|c: char| c.is_ascii_alphabetic())
            && text.bytes().all(|byte| byte.is_ascii_alphanumeric() || b"+-.".contains(&byte))
}

fn relative(text: &str) -> Url {
    let absolute = text.to_owned();
    Url { scheme: None, host: None, port: None, user: false, password: false, fragment: false, absolute }
}

pub fn parse(text: &str) -> Option<Url> {
    if text.is_empty() {
        return None;
    }
    let mut absolute = String::with_capacity(text.len());
    let mut rest = text;
    let mut scheme = None;
    if let Some(at) = text.find([':', '/', '?', '#']) {
        let (name, after) = text.split_at(at);
        if let Some(after) = after.strip_prefix(':') {
            if !is_scheme(name) {
                return name.contains(['@', '[', ']']).then(|| relative(text));
            }
            absolute.push_str(name);
            absolute.push(':');
            scheme = Some(name.to_owned());
            rest = after;
        }
    }
    let mut found = None;
    if let Some(after) = rest.strip_prefix("//") {
        let end = after.find(['/', '?', '#']).unwrap_or(after.len());
        let (head, tail) = after.split_at(end);
        let authority = authority(head)?;
        absolute.push_str("//");
        absolute.push_str(&authority.text);
        rest = tail;
        let empty = head.is_empty();
        found = (!empty).then_some(authority);
    }
    let (rest, fragment) = match rest.split_once('#') {
        Some((rest, fragment)) => (rest, Some(fragment)),
        None => (rest, None),
    };
    let (path, query) = match rest.split_once('?') {
        Some((path, query)) => (path, Some(query)),
        None => (rest, None),
    };
    component(path, b":@/", &mut absolute);
    if let Some(query) = query {
        absolute.push('?');
        component(query, b":@/?", &mut absolute);
    }
    if let Some(fragment) = fragment {
        absolute.push('#');
        component(fragment, b":@/?", &mut absolute);
    }
    let (host, port, user, password) = match found {
        Some(authority) => (authority.host, authority.port, authority.user, authority.password),
        None => (None, None, false, false),
    };
    Some(Url { scheme, host, port, user, password, fragment: fragment.is_some(), absolute })
}

pub fn parse_or_encoded(text: &str) -> Option<Url> {
    parse(text).or_else(|| parse(&query_encoded(text)))
}
